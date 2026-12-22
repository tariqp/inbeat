import AuthenticationServices
import HealthKit
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var server: URL
    private(set) var token: String?
    private(set) var kinds: Set<Kind>
    private(set) var setUp: Bool
    private(set) var allowSend = true
    private(set) var agents: [API.Agent] = []
    private(set) var workouts: [PlannedWorkout] = []
    private(set) var lastSync: Date?
    private(set) var syncing = false
    var error: String?

    private let defaults = UserDefaults.standard
    private var syncAgain = false
    private var webSession: ASWebAuthenticationSession?
    private let webContext = WebContext()

    var api: API { API(server: server, token: token) }
    var signedIn: Bool { token != nil }
    var usesOwnServer: Bool { server != Server.cloud }
    var upcoming: [PlannedWorkout] {
        workouts.filter { $0.status != "removing" && $0.plan.date >= Health.dayName(.now) }
    }

    private init() {
        server = defaults.string(forKey: "server").flatMap(Server.parse) ?? Server.cloud
        kinds = defaults.stringArray(forKey: "kinds").map { Set($0.compactMap(Kind.init)) } ?? [.workout, .heartRate, .restingHeartRate, .hrv, .sleep, .steps, .activeEnergy]
        setUp = defaults.bool(forKey: "setUp")
        lastSync = defaults.object(forKey: "lastSync") as? Date
        // The keychain outlives a deleted app; a fresh install starts signed out.
        if defaults.bool(forKey: "installed") { token = Keychain.token } else { Keychain.token = nil }
        defaults.set(true, forKey: "installed")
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
        return (answer.challenge, Crypto.sha256Hex("\(server.absoluteString)|\(answer.challenge)"))
    }

    func signIn(apple credential: ASAuthorizationAppleIDCredential, challenge: String) async throws {
        guard let data = credential.identityToken, let identity = String(data: data, encoding: .utf8) else {
            throw APIError(status: 0, message: "Apple did not return a sign-in.")
        }
        let answer: API.Token = try await api.post("auth/apple", ["identity_token": identity, "challenge": challenge])
        finishSignIn(answer.token)
    }

    func signInWithGoogle() async throws {
        let verifier = Crypto.verifier()
        let page = server.appending(path: "login/app").appending(queryItems: [URLQueryItem(name: "code_challenge", value: Crypto.challenge(verifier))])
        let back: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: "inbeat") { url, error in
                if let url { continuation.resume(returning: url) } else { continuation.resume(throwing: error ?? CancellationError()) }
            }
            session.presentationContextProvider = webContext
            webSession = session
            session.start()
        }
        guard let code = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw APIError(status: 0, message: "Google sign-in did not finish.")
        }
        let answer: API.Token = try await api.post("auth/code", ["code": code, "code_verifier": verifier])
        finishSignIn(answer.token)
    }

    private func finishSignIn(_ token: String) {
        Keychain.token = token
        self.token = token
        Kind.allCases.forEach(Health.shared.reset)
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
        setUp = false
        defaults.removeObject(forKey: "lastSync")
        defaults.set(false, forKey: "setUp")
        Kind.allCases.forEach(Health.shared.reset)
    }

    // MARK: Sharing

    func share(_ wanted: Set<Kind>, allowSend send: Bool) async throws {
        try await Health.shared.authorize(wanted)
        if send { _ = await Watch.authorize() }
        for kind in Kind.allCases where !wanted.contains(kind) {
            try await api.call("DELETE", "samples/\(kind.rawValue)")
            Health.shared.reset(kind)
        }
        try await api.call("PATCH", "me", ["allow_send": send])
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
            allowSend = me.allowSend
            agents = try await api.get("agents")
            for kind in Kind.allCases where kinds.contains(kind) {
                do {
                    try await Health.shared.sync(kind, with: api)
                } catch let error as HKError where error.code == .errorDatabaseInaccessible || error.code == .errorNoData || error.code == .errorAuthorizationNotDetermined {
                    continue // The phone is locked, or there is nothing of this kind.
                }
            }
            guard token == api.token else { return }
            if kinds.contains(.sleep) { await MorningReport.sleepSynced() }
            lastSync = .now
            defaults.set(lastSync, forKey: "lastSync")
            error = nil
        } catch let problem as APIError where problem.status == 401 {
            if token == api.token { forget() }
        } catch {
            self.error = error.localizedDescription
        }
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

private final class WebContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}
