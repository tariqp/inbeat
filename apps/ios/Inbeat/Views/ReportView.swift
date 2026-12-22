import SwiftUI

struct ReportView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MorningReport.onKey) private var on = false
    @AppStorage(MorningReport.appKey) private var app = MorningReport.App.claude
    @AppStorage(MorningReport.questionKey) private var question = MorningReport.suggestion
    @State private var error: String?

    var body: some View {
        Page(title: "Morning report") {
            Card {
                Toggle(isOn: Binding { on } set: { change(to: $0) }) {
                    Row(icon: "sunrise", title: "Tell me when my sleep is ready", detail: "Tap the notification to get your report") { EmptyView() }
                }
                .tint(.good)
                .accessibilityIdentifier("report_on")
            }
            ErrorText(text: error, id: "report_error")
            Card(title: "Ask") {
                HStack {
                    Text("Agent")
                    Spacer()
                    Picker("Agent", selection: $app) { ForEach(MorningReport.App.allCases) { Text($0.name).tag($0) } }
                        .labelsHidden().accessibilityIdentifier("report_agent")
                }
                .frame(minHeight: 58)
                Line()
                TextField("What do you want to know?", text: $question, axis: .vertical)
                    .lineLimit(4...12).padding(.vertical, 14)
                    .accessibilityLabel("Your question").accessibilityIdentifier("report_question")
            }
            Button("Try it now") { MorningReport.ask() }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("report_try")
            Text("Your question is also copied, in case \(app.name) opens without it.")
                .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func change(to wanted: Bool) {
        error = nil
        guard wanted else {
            on = false
            MorningReport.turnOff()
            return
        }
        guard model.kinds.contains(.sleep) else {
            error = "Share your sleep first, under Shared data."
            return
        }
        Task {
            on = await MorningReport.turnOn()
            if on { await model.sync() } else { error = "Allow notifications for inbeat in the Settings app." }
        }
    }
}
