import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var code: String?
    @State private var copied = false
    @State private var error: String?

    private var address: String { model.server.appending(path: "mcp").absoluteString }

    var body: some View {
        Page(title: "Connect an agent") {
            Card(title: "1 · Add this address as a connector in your agent") {
                HStack {
                    Text(address).font(.subheadline.monospaced()).textSelection(.enabled).accessibilityIdentifier("mcp_address")
                    Spacer(minLength: 8)
                    Button(copied ? "Copied" : "Copy") { UIPasteboard.general.string = address; copied = true }
                        .font(.subheadline.weight(.semibold)).frame(minWidth: 60, minHeight: 44).accessibilityIdentifier("mcp_address_copy")
                }
                .frame(minHeight: 60)
            }
            Card(title: "2 · Enter this code on the page that opens") {
                if let code {
                    VStack(spacing: 4) {
                        Text(code).font(.largeTitle.monospaced().weight(.medium)).textSelection(.enabled).accessibilityIdentifier("pair_code")
                        Text("Works once, for 10 minutes").font(.footnote).foregroundStyle(Color.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 100)
                } else {
                    Button("Show code") {
                        Task {
                            do { let answer: API.PairCode = try await model.api.post("pair"); code = answer.code; error = nil }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 60).accessibilityIdentifier("pair_code_show")
                }
            }
            ErrorText(text: error, id: "connect_error")
            Text("Only enter the code on \(model.server.host() ?? "your server").")
                .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4)
        }
        .onDisappear { Task { await model.refreshAgents() } }
    }
}
