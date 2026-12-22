import SwiftUI

struct ReportsView: View {
    private let reports = Reports.shared

    var body: some View {
        Page(title: "Reports") {
            Text("inbeat tells you when it is time. Tap, and your agent writes the report.")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            Card {
                ForEach(reports.all) { report in
                    NavigationLink { ReportView(report) } label: {
                        Row(icon: report.icon, title: report.title, detail: report.when) {
                            HStack(spacing: 8) {
                                Text(report.on ? "On" : "Off").font(.subheadline).foregroundStyle(report.on ? Color.good : Color.muted)
                                    .accessibilityIdentifier("report_status")
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("report_row")
                    if report != reports.all.last || reports.all.count < Reports.limit { Line() }
                }
                if reports.all.count < Reports.limit {
                    NavigationLink { ReportView() } label: { Row(icon: "plus", title: "New report") { Chevron() } }
                        .buttonStyle(.plain).accessibilityIdentifier("report_new")
                }
            }
        }
    }
}

/// Changes to a report are saved as they are made; a new one is saved with its button.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var report: Report
    @State private var error: String?
    @State private var confirm = false
    private let isNew: Bool

    init(_ existing: Report? = nil) {
        _report = State(initialValue: existing ?? Report())
        isNew = existing == nil
    }

    var body: some View {
        Page(title: isNew ? "New report" : report.title) {
            Card {
                if !isNew {
                    Toggle(isOn: Binding { report.on } set: { $0 ? turnOn() : (report.on = false) }) {
                        Row(icon: "bell", title: "Notify me") { EmptyView() }
                    }
                    .tint(.good).accessibilityIdentifier("report_on")
                    Line()
                }
                TextField("Name", text: $report.name)
                    .frame(minHeight: 58).accessibilityIdentifier("report_name")
            }
            Card(title: "When") {
                ForEach(Report.Moment.allCases) { moment in
                    if moment != Report.Moment.allCases.first { Line() }
                    Button { report.moment = moment } label: {
                        Row(title: moment.name) {
                            if report.moment == moment { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(report.moment == moment ? .isSelected : [])
                    .accessibilityIdentifier("report_when_\(moment.rawValue)")
                }
                if report.moment == .days {
                    HStack(spacing: 4) { ForEach(Report.weekOrder, id: \.self, content: day) }.padding(.bottom, 6)
                    Line()
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                        .frame(minHeight: 58).accessibilityIdentifier("report_time")
                }
            }
            if let kind = report.needs, !model.kinds.contains(kind) {
                ErrorText(text: "Share your \(kind.title.lowercased()) first, in Settings › Shared data.", id: "report_needs")
            }
            Card(title: "What to ask") {
                HStack {
                    Text("Agent")
                    Spacer()
                    Picker("Agent", selection: $report.app) { ForEach(AgentApp.allCases) { Text($0.name).tag($0) } }
                        .labelsHidden().accessibilityIdentifier("report_agent")
                }
                .frame(minHeight: 58)
                Line()
                TextField("What do you want to know?", text: $report.question, axis: .vertical)
                    .lineLimit(4...12).padding(.vertical, 14)
                    .accessibilityLabel("Your question").accessibilityIdentifier("report_question")
                if let first = Report.first.first(where: { $0.id == report.id }), first.question != report.question {
                    Line()
                    Button("Use the suggested question") { report.question = first.question }
                        .font(.subheadline).frame(maxWidth: .infinity, minHeight: 48).accessibilityIdentifier("report_reset")
                }
            }
            ErrorText(text: error, id: "report_error")
            if isNew {
                Button("Add report") { add() }
                    .buttonStyle(MainButton()).disabled(!report.isComplete).accessibilityIdentifier("report_add")
            } else {
                Button("Try it now") { report.ask() }
                    .buttonStyle(MainButton(filled: false)).disabled(!report.isComplete).accessibilityIdentifier("report_try")
                Button("Delete report") { confirm = true }
                    .foregroundStyle(Color.bad).frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("report_delete")
            }
            Text("Your question is also copied, in case \(report.app.name) opens without it.")
                .font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: report) { if !isNew { Reports.shared.save(report) } }
        .confirmationDialog("Delete \(report.title)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete report", role: .destructive) {
                Reports.shared.delete(report)
                dismiss()
            }.accessibilityIdentifier("report_delete_confirm")
        }
    }

    private func day(_ day: Int) -> some View {
        let chosen = report.weekdays.contains(day)
        return Button { report.weekdays.formSymmetricDifference([day]) } label: {
            Text(Calendar.current.veryShortWeekdaySymbols[day - 1]).font(.subheadline.weight(.semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(chosen ? Color.onInk : Color.ink)
                .background(chosen ? Color.ink : Color.inner, in: .circle)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("report_day_\(day)")
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: report.minutes / 60, minute: report.minutes % 60, second: 0, of: .now) ?? .now
        } set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            report.minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    private func turnOn() {
        error = nil
        Task {
            if await Reports.shared.allowed() {
                report.on = true
                Reports.shared.save(report)
                await model.sync()
            } else { error = "Allow notifications for inbeat in the Settings app." }
        }
    }

    /// Without permission it is still added, but off.
    private func add() {
        Task {
            report.on = await Reports.shared.allowed()
            Reports.shared.save(report)
            dismiss()
            if report.on { await model.sync() }
        }
    }
}
