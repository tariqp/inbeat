import SwiftUI

struct ShareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kinds: Set<Kind> = []
    @State private var send = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Page(title: "Choose what to share") {
            VStack(alignment: .leading, spacing: 8) {
                Text("What you turn on is copied from Apple Health to **\(model.server.host() ?? "your server")**\(model.usesOwnServer ? "" : ", run by the maker of inbeat"). Whoever runs the server can read it.")
                Text("Agents you approve can read all of it. What they read goes to the company behind them, such as Anthropic or OpenAI.")
            }
            .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            .accessibilityElement(children: .combine).accessibilityIdentifier("share_explanation")
            Card {
                ForEach(Kind.allCases) { kind in
                    if kind != Kind.allCases.first { Line() }
                    Toggle(isOn: Binding { kinds.contains(kind) } set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } }) {
                        Row(icon: kind.icon, title: kind.title) { EmptyView() }
                    }
                    .accessibilityIdentifier("share_\(kind.rawValue)")
                }
            }
            Card {
                Toggle(isOn: $send) { Row(icon: "applewatch", title: "Send workouts to Apple Watch", detail: "Agents can add workouts to your watch") { EmptyView() } }
                    .accessibilityIdentifier("share_send_workouts")
            }
            ErrorText(text: error, id: "share_error")
            Button(model.setUp ? "Save" : "Agree and continue") {
                busy = true
                error = nil
                Task {
                    do {
                        let first = !model.setUp
                        try await model.share(kinds, allowSend: send)
                        if !first { dismiss() }
                    } catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
            .buttonStyle(MainButton()).disabled(busy || (!model.setUp && kinds.isEmpty && !send))
            .accessibilityIdentifier("share_save")
            Text("You can change this at any time. Turning something off also deletes it from the server.")
                .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if !model.usesOwnServer {
                Link("Privacy", destination: Server.privacy)
                    .font(.footnote).foregroundStyle(Color.muted).underline().frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("open_privacy")
            }
        }
        .tint(.good)
        .onAppear { kinds = model.kinds; send = model.allowSend }
    }
}
