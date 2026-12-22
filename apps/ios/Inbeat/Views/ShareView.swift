import SwiftUI

struct ShareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kinds: Set<Kind> = []
    @State private var send = true
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Page(title: "Choose what to share") {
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
            Button(model.setUp ? "Save" : "Allow in Apple Health") {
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
            .buttonStyle(MainButton()).disabled(busy)
            .accessibilityIdentifier("share_save")
            Text("Turning something off also deletes it from your server.")
                .font(.footnote).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
        }
        .tint(.good)
        .onAppear { kinds = model.kinds; send = model.allowSend }
    }
}
