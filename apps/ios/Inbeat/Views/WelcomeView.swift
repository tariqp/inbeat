// import AuthenticationServices
import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    // Sign in with Apple is off for now: everyone signs in with a code from their server.
    // To bring it back, uncomment this file and let ServerView continue without a code.
//     @Environment(\.colorScheme) private var scheme
//     @State private var nonce: (challenge: String, nonce: String)?
//     @State private var busy = false
//     @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image("Logo").resizable().scaledToFit().frame(width: 210).accessibilityLabel("inbeat")
            Text("Your Health data, in your own agent.")
                .font(.title3).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                .padding(.top, 22).accessibilityAddTraits(.isHeader)
            Spacer()
            VStack(spacing: 14) {
                Text("It goes from this phone to a server you choose, and nowhere else until you approve an agent.")
                    .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                NavigationLink(model.server == nil ? "Enter your server" : "Sign in") { ServerView() }
                    .buttonStyle(MainButton()).accessibilityIdentifier("open_server")
//                 ErrorText(text: error, id: "sign_in_error")
//                     SignInWithAppleButton(.continue) { request in
//                         request.requestedScopes = [.email]
//                         request.nonce = nonce?.nonce
//                     } onCompletion: { result in
//                         finish(result)
//                     }
//                     .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
//                     .frame(height: 54)
//                     .clipShape(.rect(cornerRadius: 16))
//                     .disabled(nonce == nil || busy)
//                     .opacity(nonce == nil ? 0.4 : 1)
//                     .accessibilityIdentifier("sign_in_apple")
                HStack(spacing: 24) {
                    Link("How to run a server", destination: Server.guide).accessibilityIdentifier("open_guide")
                    Link("Privacy", destination: Server.privacy).accessibilityIdentifier("open_privacy")
                }
                .font(.footnote).foregroundStyle(Color.muted).frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.ink)
        .background(Color.page)
//         .task(id: model.server) { await prepare() }
    }

//     /// Apple's button needs the nonce before it is tapped.
//     private func prepare() async {
//         nonce = nil
//         error = nil
//         guard model.server != nil else { return }
//         do {
//             nonce = try await model.appleNonce()
//         } catch is CancellationError {
//         } catch {
//             self.error = "\(model.serverName) cannot be reached. \(error.localizedDescription)"
//         }
//     }

//     private func finish(_ result: Result<ASAuthorization, any Error>) {
//         switch result {
//         case .success(let authorization):
//             guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let challenge = nonce?.challenge else { return }
//             run { try await model.signIn(apple: credential, challenge: challenge) }
//         case .failure(let problem):
//             if (problem as? ASAuthorizationError)?.code != .canceled { error = problem.localizedDescription }
//         }
//     }

//     private func run(_ work: @escaping () async throws -> Void) {
//         busy = true
//         error = nil
//         Task {
//             do { try await work() } catch {
//                 let text = error.localizedDescription
//                 await prepare() // A challenge works once.
//                 self.error = text
//             }
//             busy = false
//         }
//     }
}
