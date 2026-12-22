import AuthenticationServices
import HealthKit
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    /// There is no default: inbeat has no server of its own.
    private(set) var server: URL?
    private(set) var token: String?
    private(set) var kinds: Set<Kind>
    private(set) var setUp: Bool
    private(set) var allowSend = false
    private(set) var agents: [API.Agent] = []
    private(set) var workouts: [PlannedWorkout] = []
    private(set) var lastSync: Date?
    private(set) var syncing = false
    var error: String?

    private let defaults = UserDefaults.standard
    private var syncAgain = false
    /// Health is encrypted while the phone is locked, so a sync in the background can find it closed.
    private var waitingForUnlock = false

    var api: API { API(server: server, token: token) }
    var signedIn: Bool { token != nil }
    var serverName: String { server?.host() ?? "your server" }
    var upcoming: [PlannedWorkout] {
        workouts.filter { $0.status != "removing" && $0.plan.date >= Health.dayName(.now) }
    }

    private init() {
        server = defaults.string(forKey: "server").flatMap(Server.parse)
        // Nothing is shared until the user turns it on.
        kinds = Set((defaults.stringArray(forKey: "kinds") ?? []).compactMap(Kind.init))
        setUp = defaults.bool(forKey: "setUp")
        lastSync = defaults.object(forKey: "lastSync") as? Date
        // The keychain outlives a deleted app; a fresh install starts signed out.
        if defaults.bool(forKey: "installed") { token = Keychain.token } else { Keychain.token = nil }
        defaults.set(true, forKey: "installed")
        if server == nil, token != nil {
            server = Server.former
            defaults.set(Server.former.absoluteString, forKey: "server")
        }
        #if DEBUG
        // Signs in to a local server; see CONTRIBUTING.md. It is remembered, so the app also works when opened by hand.
        let environment = ProcessInfo.processInfo.environment
        if let url = environment["INBEAT_SERVER"].flatMap(Server.parse), let session = environment["INBEAT_TOKEN"], session != token {
            server = url
            defaults.set(url.absoluteString, forKey: "server")
            token = session
            Keychain.token = session
            Kind.allCases.forEach(Health.shared.reset)
        }
        #endif
    }

    // MARK: Server and sign-in

    /// Accounts belong to one server, so changing it signs out.
    func use(_ url: URL) async throws {
        let info: API.Info = try await API(server: url).get("info")
        guard info.name == "inbeat" else { throw APIError(status: 0, message: "This is not an inbeat server.") }
        guard url != server else { return }
        await signOut()
        server = url
        defaults.set(url.absoluteString, forKey: "server")
    }

    /// The nonce holds the server's address, so that server cannot use this sign-in anywhere else.
    func appleNonce() async throws -> (challenge: String, nonce: String) {
        let answer: API.Challenge = try await api.post("auth/challenge")
        return (answer.challenge, Crypto.sha256Hex("\(server?.absoluteString ?? "")|\(answer.challenge)"))
    }

    func signIn(apple credential: ASAuthorizationAppleIDCredential, challenge: String) async throws {
        guard let data = credential.identityToken, let identity = String(data: data, encoding: .utf8) else {
            throw APIError(status: 0, message: "Apple did not return a sign-in.")
        }
        let answer: API.Token = try await api.post("auth/apple", ["identity_token": identity, "challenge": challenge])
        finishSignIn(answer.token)
    }

    /// A code made on the user's own server, for signing in without Apple.
    func signIn(code: String) async throws {
        let answer: API.Token = try await api.post("auth/code", ["code": code])
        finishSignIn(answer.token)
    }

    private func finishSignIn(_ token: String) {
        Keychain.token = token
        self.token = token
        Kind.allCases.forEach(Health.shared.reset)
        Reports.shared.scheduleAll()
        if setUp { Task { await sync() } }
    }

    func signOut() async {
        if signedIn { try? await api.call("POST", "signout") }
        forget()
    }

    func deleteAccount() async throws {
        try await api.call("DELETE", "me")
        for workout in workouts { await Watch.remove(workout.id) }
        forget()
    }

    private func forget() {
        Keychain.token = nil
        token = nil
        agents = []
        workouts = []
        lastSync = nil
        defaults.removeObject(forKey: "lastSync")
        // Consent was for that account on that server.
        askAgain()
        Kind.allCases.forEach(Health.shared.reset)
        Reports.shared.scheduleAll() // Signed out, so none are left waiting.
    }

    // MARK: Sharing

    /// Back to the sharing page, with everything off.
    private func askAgain() {
        setUp = false
        kinds = []
        allowSend = false
        defaults.removeObject(forKey: "kinds")
        defaults.set(false, forKey: "setUp")
    }

    func share(_ wanted: Set<Kind>, allowSend send: Bool, words: Consent.Words) async throws {
        try await Health.shared.authorize(wanted)
        if send { _ = await Watch.authorize() }
        // Recorded before anything is sent. The server deletes what is not wanted any more.
        try await api.call("POST", "consent", Consent(kinds: wanted, allowSend: send, words: words))
        for kind in Kind.allCases where !wanted.contains(kind) { Health.shared.reset(kind) }
        // Sent once more, now with the details the user has just agreed to.
        if wanted.contains(.workout), !defaults.bool(forKey: Health.courseKey) { Health.shared.reset(.workout) }
        defaults.set(wanted.contains(.workout), forKey: Health.courseKey)
        allowSend = send
        kinds = wanted
        setUp = true
        defaults.set(wanted.map(\.rawValue), forKey: "kinds")
        defaults.set(true, forKey: "setUp")
        observe()
        Task { await sync() }
    }

    private var observed: Set<Kind> = []
    func observe() {
        guard signedIn, setUp else { return }
        let new = kinds.subtracting(observed)
        observed.formUnion(new)
        Health.shared.observe(new) { await AppModel.shared.sync() }
    }

    // MARK: Sync

    func sync() async {
        guard signedIn, setUp else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        defer { syncing = false }
        repeat {
            syncAgain = false
            await syncOnce()
        } while syncAgain
    }

    private func syncOnce() async {
        let api = api
        do {
            workouts = try await Watch.sync(with: api)
            let me: API.Me = try await api.get("me")
            // Set up before consent was recorded: ask again, and send nothing until then.
            if me.consented == false {
                guard token == api.token else { return }
                return askAgain()
            }
            allowSend = me.allowSend
            agents = try await api.get("agents")
            waitingForUnlock = false
            for kind in Kind.allCases where kinds.contains(kind) {
                do {
                    try await Health.shared.sync(kind, with: api)
                } catch let error as HKError where error.code == .errorNoData || error.code == .errorAuthorizationNotDetermined {
                    continue // There is nothing of this kind.
                } catch let error as HKError where error.code == .errorDatabaseInaccessible {
                    // Not a finished sync, so the time of the last one stays. Each kind goes on from where it was.
                    waitingForUnlock = true
                    return
                }
            }
            guard token == api.token else { return }
            await Reports.shared.synced(kinds)
            lastSync = .now
            defaults.set(lastSync, forKey: "lastSync")
            error = nil
        } catch let problem as APIError where problem.status == 401 {
            if token == api.token { forget() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Call when the phone is unlocked.
    func unlocked() async {
        if waitingForUnlock { await sync() }
    }

    func refreshAgents() async {
        if let fresh: [API.Agent] = try? await api.get("agents") { agents = fresh }
    }

    func remove(_ agent: API.Agent) async {
        do {
            try await api.call("DELETE", "agents/\(agent.id)")
            agents.removeAll { $0.id == agent.id }
        } catch { self.error = error.localizedDescription }
    }

    func remove(_ workout: PlannedWorkout) async {
        do {
            await Watch.remove(workout.id)
            try await api.call("DELETE", "workouts/\(workout.id)")
            workouts.removeAll { $0.id == workout.id }
        } catch { self.error = error.localizedDescription }
    }
}

