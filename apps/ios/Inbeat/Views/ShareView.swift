import SwiftUI

struct ShareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kinds: Set<Kind> = []
    @State private var send = false
    @State private var busy = false
    @State private var error: String?

    private var words: Consent.Words { .init(server: model.server) }

    var body: some View {
        Page(title: "Choose what to share") {
            VStack(alignment: .leading, spacing: 8) {
                Text(words.destination)
                Text(words.agents)
            }
            .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            .accessibilityElement(children: .combine).accessibilityIdentifier("share_explanation")
            Card {
                Toggle(isOn: Binding { kinds.count == Kind.allCases.count } set: { kinds = $0 ? Set(Kind.allCases) : [] }) {
                    Row(icon: "checkmark", title: "All Health data", detail: "Everything listed below") { EmptyView() }
                }
                .accessibilityIdentifier("share_all")
            }
            ForEach(Kind.groups, id: \.title) { group in
                Card(title: group.title) {
                    ForEach(group.kinds) { kind in
                        if kind != group.kinds.first { Line() }
                        Toggle(isOn: Binding { kinds.contains(kind) } set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } }) {
                            Row(icon: kind.icon, title: kind.title, detail: kind == .workout ? words.workouts : nil) { EmptyView() }
                        }
                        .accessibilityIdentifier("share_\(kind.rawValue)")
                    }
                }
            }
            Card {
                Toggle(isOn: $send) { Row(icon: "applewatch", title: words.send, detail: words.sendDetail) { EmptyView() } }
                    .accessibilityIdentifier("share_send_workouts")
            }
            ErrorText(text: error, id: "share_error")
            Button(model.setUp ? "Save" : "Agree and continue") {
                busy = true
                error = nil
                Task {
                    do {
                        let first = !model.setUp
                        try await model.share(kinds, allowSend: send, words: words)
                        if !first { dismiss() }
                    } catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
            .buttonStyle(MainButton()).disabled(busy || (!model.setUp && kinds.isEmpty && !send))
            .accessibilityIdentifier("share_save")
            Text(words.change)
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
