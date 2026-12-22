import SwiftUI

struct ServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false

    private var usesCode: Bool { !model.signedIn }

    var body: some View {
        Page(title: "Your server") {
            Text("inbeat has no server of its own. Yours keeps the Health data you share, so your agents can read it when your phone is asleep.")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            Card(title: "Address") {
                TextField("health.example.com", text: $address)
                    .font(.body.monospaced()).keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .frame(minHeight: 56)
                    .accessibilityLabel("Server address").accessibilityIdentifier("server_address")
            }
            if !model.signedIn {
                Card(title: "Sign-in code") {
                    TextField("ABCD-2345", text: $code)
                        .font(.body.monospaced()).textContentType(.oneTimeCode)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .frame(minHeight: 56)
                        .accessibilityLabel("Sign-in code").accessibilityIdentifier("server_code")
                }
                Text("Whoever runs the server makes it. The guide shows how.")
                    .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4)
            }
            ErrorText(text: error, id: "server_error")
            Button(busy ? "Checking…" : usesCode ? "Sign in" : "Save") {
                if model.signedIn && Server.parse(address) != model.server { confirm = true } else { save() }
            }
            .buttonStyle(MainButton()).disabled(busy || address.isEmpty || (usesCode && code.isEmpty))
            .accessibilityIdentifier("server_save")
            Link("How to run a server", destination: Server.guide)
                .font(.footnote).foregroundStyle(Color.muted).underline().frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("open_guide")
        }
        .onAppear { if address.isEmpty { address = model.server?.absoluteString ?? "" } }
        .confirmationDialog("Change server?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Change and sign out", role: .destructive) { save() }.accessibilityIdentifier("server_change_confirm")
        } message: {
            Text("You sign in again on the new server and connect your agents there. Data on the old server stays until you delete that account.")
        }
    }

    private func save() {
        guard let url = Server.parse(address) else {
            error = "Enter an https address, such as https://health.example.com. Plain http only works on your own network."
            return
        }
        let signsIn = usesCode // Changing the server signs out, so this is decided first.
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { try await model.use(url) } catch {
                self.error = "No inbeat server answered at \(url.absoluteString). \(error.localizedDescription)"
                return
            }
            do {
                if signsIn { try await model.signIn(code: code) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
