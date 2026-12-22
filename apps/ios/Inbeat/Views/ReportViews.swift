import SwiftUI

struct ReportsView: View {
    var body: some View {
        Page(title: "Reports") {
            Text("inbeat tells you when there is something new. Tap, and your agent writes the report.")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            Card {
                ForEach(Report.allCases) { report in
                    if report != Report.allCases.first { Line() }
                    ReportRow(report: report)
                }
            }
        }
    }
}

struct ReportRow: View {
    let report: Report
    @AppStorage private var on: Bool

    init(report: Report) {
        self.report = report
        _on = AppStorage(wrappedValue: false, report.onKey)
    }

    var body: some View {
        NavigationLink { ReportView(report: report) } label: {
            Row(icon: report.icon, title: report.title, detail: report.when) {
                HStack(spacing: 8) {
                    Text(on ? "On" : "Off").font(.subheadline).foregroundStyle(on ? Color.good : Color.muted)
                        .accessibilityIdentifier("report_\(report.rawValue)_status")
                    Chevron()
                }
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("open_report_\(report.rawValue)")
    }
}

struct ReportView: View {
    let report: Report
    @Environment(AppModel.self) private var model
    @AppStorage private var on: Bool
    @AppStorage private var question: String
    @AppStorage(AgentApp.key) private var app = AgentApp.claude
    @AppStorage(Report.weekdayKey) private var weekday = Report.defaultWeekday
    @AppStorage(Report.minutesKey) private var minutes = Report.defaultMinutes
    @State private var error: String?

    init(report: Report) {
        self.report = report
        _on = AppStorage(wrappedValue: false, report.onKey)
        _question = AppStorage(wrappedValue: report.suggestion, report.questionKey)
    }

    var body: some View {
        Page(title: report.title) {
            Card {
                Toggle(isOn: Binding { on } set: { change(to: $0) }) {
                    Row(icon: "bell", title: "Notify me", detail: report.when) { EmptyView() }
                }
                .tint(.good)
                .accessibilityIdentifier("report_on")
                if report == .week {
                    Line()
                    HStack {
                        Picker("Day", selection: $weekday) {
                            ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                        }
                        .labelsHidden().accessibilityIdentifier("report_weekday")
                        Spacer()
                        DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                            .labelsHidden().accessibilityIdentifier("report_time")
                    }
                    .frame(minHeight: 58)
                }
            }
            ErrorText(text: error, id: "report_error")
            Card(title: "What to ask") {
                HStack {
                    Text("Agent")
                    Spacer()
                    Picker("Agent", selection: $app) { ForEach(AgentApp.allCases) { Text($0.name).tag($0) } }
                        .labelsHidden().accessibilityIdentifier("report_agent")
                }
                .frame(minHeight: 58)
                Line()
                TextField("What do you want to know?", text: $question, axis: .vertical)
                    .lineLimit(4...12).padding(.vertical, 14)
                    .accessibilityLabel("Your question").accessibilityIdentifier("report_question")
                if question != report.suggestion {
                    Line()
                    Button("Use the suggested question") { question = report.suggestion }
                        .font(.subheadline).frame(maxWidth: .infinity, minHeight: 48).accessibilityIdentifier("report_reset")
                }
            }
            Button("Try it now") { report.ask() }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("report_try")
            Text("Your question is also copied, in case \(app.name) opens without it.")
                .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: [weekday, minutes]) { if on, report == .week { Task { await Report.scheduleWeek() } } }
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    private func change(to wanted: Bool) {
        error = nil
        guard wanted else {
            on = false
            report.turnOff()
            return
        }
        if let kind = report.needs, !model.kinds.contains(kind) {
            error = "Share your \(kind.title.lowercased()) first, in Settings › Shared data."
            return
        }
        Task {
            on = await report.turnOn()
            if on { await model.sync() } else { error = "Allow notifications for inbeat in the Settings app." }
        }
    }
}
