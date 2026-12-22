import SwiftUI

struct ServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var own = false
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false

    private var wanted: URL? { own ? Server.parse(address) : Server.cloud }

    var body: some View {
        Page(title: "Server") {
            Card {
                choice("inbeat cloud", "Hosted for you", selected: !own, id: "server_cloud") { own = false }
                Line()
                choice("Your own server", "Your data stays with you", selected: own, id: "server_own") { own = true }
            }
            if own {
                Card(title: "Server address") {
                    TextField("health.example.com", text: $address)
                        .font(.body.monospaced()).keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .frame(minHeight: 56)
                        .accessibilityLabel("Server address").accessibilityIdentifier("server_address")
                }
            }
            ErrorText(text: error, id: "server_error")
            Button(busy ? "Checking…" : "Save") {
                if model.signedIn && wanted != model.server { confirm = true } else { save() }
            }
            .buttonStyle(MainButton()).disabled(busy || (own && address.isEmpty))
            .accessibilityIdentifier("server_save")
        }
        .onAppear {
            own = model.usesOwnServer
            if own { address = model.server.absoluteString }
        }
        .confirmationDialog("Change server?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Change and sign out", role: .destructive) { save() }.accessibilityIdentifier("server_change_confirm")
        } message: {
            Text("You sign in again on the new server and connect your agents there. Data on the old server stays until you delete that account.")
        }
    }

    private func choice(_ title: String, _ detail: String, selected: Bool, id: String, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Row(title: title, detail: detail) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(selected ? Color.ink : Color.muted)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func save() {
        guard let url = wanted else {
            error = "Enter an https address, such as https://health.example.com. Plain http only works on your own network."
            return
        }
        busy = true
        error = nil
        Task {
            do {
                try await model.use(url)
                dismiss()
            } catch { self.error = "No inbeat server answered at \(url.absoluteString). \(error.localizedDescription)" }
            busy = false
        }
    }
}
