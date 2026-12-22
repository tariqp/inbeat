import AuthenticationServices
import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var google = false
    @State private var nonce: (challenge: String, nonce: String)?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 20) {
                Image("Logo").resizable().scaledToFit().frame(width: 230).accessibilityLabel("inbeat")
                Text("Your Health data,\nin your own agent.").font(.title.weight(.light)).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 60)
            Card {
                step(1, "Allow Apple Health")
                Line()
                step(2, "Connect Claude or ChatGPT")
                Line()
                step(3, "Ask. Get workouts on your watch.")
            }
            VStack(spacing: 10) {
                SignInWithAppleButton(.continue) { request in
                    request.requestedScopes = [.email]
                    request.nonce = nonce?.nonce
                } onCompletion: { result in
                    finish(result)
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 52)
                .clipShape(.rect(cornerRadius: 16))
                .disabled(nonce == nil || busy)
                .opacity(nonce == nil ? 0.4 : 1)
                .accessibilityIdentifier("sign_in_apple")
                if google {
                    Button("Continue with Google") { run { try await model.signInWithGoogle() } }
                        .buttonStyle(MainButton(filled: false)).disabled(busy)
                        .accessibilityIdentifier("sign_in_google")
                }
                ErrorText(text: error, id: "sign_in_error")
            }
            NavigationLink { ServerView() } label: {
                Row(icon: "server.rack", title: "Server", detail: model.usesOwnServer ? model.server.host() : "inbeat cloud") { Chevron() }
                    .padding(.horizontal, 16)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("open_server")
            if !model.usesOwnServer {
                Link("Privacy", destination: Server.privacy)
                    .font(.footnote).foregroundStyle(Color.muted).underline().frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("open_privacy")
            }
        }
        .task(id: model.server) { await prepare() }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text("\(number)").font(.footnote.weight(.semibold)).frame(width: 28, height: 28).overlay { Circle().stroke(Color.line) }
            Text(text)
            Spacer()
        }
        .frame(minHeight: 56)
    }

    /// Apple's button needs the nonce before it is tapped.
    private func prepare() async {
        nonce = nil
        google = false
        error = nil
        do {
            nonce = try await model.appleNonce()
            let info: API.Info = try await model.api.get("info")
            google = info.google
        } catch is CancellationError {
        } catch {
            self.error = "\(model.server.host() ?? "The server") cannot be reached. \(error.localizedDescription)"
        }
    }

    private func finish(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let challenge = nonce?.challenge else { return }
            run { try await model.signIn(apple: credential, challenge: challenge) }
        case .failure(let problem):
            if (problem as? ASAuthorizationError)?.code != .canceled { error = problem.localizedDescription }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do { try await work() } catch {
                let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                let text = error.localizedDescription
                await prepare() // A challenge works once.
                if !cancelled { self.error = text }
            }
            busy = false
        }
    }
}
