import UIKit
import UserNotifications

/// The agent apps a report can open.
enum AgentApp: String, Codable, CaseIterable, Identifiable {
    case claude, chatgpt, mistral, perplexity, grok
    var id: String { rawValue }
    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .mistral: "Vibe"
        case .perplexity: "Perplexity"
        case .grok: "Grok"
        }
    }

    /// In the asset catalog. The logos belong to the companies behind the agents.
    var logo: String { "agent-\(rawValue)" }

    /// Takes the question as q.
    private var page: String {
        switch self {
        case .claude: "https://claude.ai/new"
        case .chatgpt: "https://chatgpt.com/"
        case .mistral: "https://chat.mistral.ai/chat"
        case .perplexity: "https://www.perplexity.ai/search"
        case .grok: "https://grok.com/"
        }
    }

    func link(asking question: String) -> URL {
        var parts = URLComponents(string: page)!
        parts.queryItems = [URLQueryItem(name: "q", value: question)]
        // A plain + would arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}

/// A question the user wrote, and when to be reminded to ask it.
struct Report: Codable, Identifiable, Equatable {
    enum Moment: String, Codable, CaseIterable, Identifiable {
        case sleep, workout, days
        var id: String { rawValue }
        var name: String {
            switch self {
            case .sleep: "When your sleep is ready"
            case .workout: "When a workout has synced"
            case .days: "On days you choose"
            }
        }
    }

    var id = UUID().uuidString
    var name = ""
    var on = false
    var moment = Moment.days
    /// 1 is Sunday, as in Calendar. Only for `days`, like the minutes after midnight.
    var weekdays: Set<Int> = [1]
    var minutes = 18 * 60
    var app = AgentApp.claude
    var question = ""

    /// What a new user starts with. All of them can be changed or deleted.
    static let first = [
        Report(id: "morning", name: "Morning", moment: .sleep, question: """
            Use inbeat to look at last night's sleep, my resting heart rate and HRV, and my training this week. \
            Compare them with my last 30 days. Give me a short report and one suggestion for today.
            """),
        Report(id: "workout", name: "After a workout", moment: .workout, question: """
            Use inbeat to look at my latest workout, with my heart rate during it. \
            Compare it with similar workouts from the last 60 days. Tell me briefly what went well and how much rest I need.
            """),
        Report(id: "week", name: "Your week", question: """
            Use inbeat to look at my training, sleep, resting heart rate and HRV this week. \
            Compare them with the four weeks before. Give me a short summary and a plan for next week.
            """),
    ]

    var title: String { name.trimmed.isEmpty ? "Report" : name.trimmed }
    var isComplete: Bool { !name.trimmed.isEmpty && !question.trimmed.isEmpty && (moment != .days || !weekdays.isEmpty) }
    var icon: String {
        switch moment {
        case .sleep: "sunrise"
        case .workout: "figure.run"
        case .days: "calendar"
        }
    }
    /// The Health data without which it is never sent.
    var needs: Kind? {
        switch moment {
        case .sleep: .sleep
        case .workout: .workout
        case .days: nil
        }
    }
    var when: String {
        guard moment == .days else { return moment.name }
        let calendar = Calendar.current
        let time = (calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now).formatted(date: .omitted, time: .shortened)
        let days = Self.weekOrder.filter(weekdays.contains)
        switch days.count {
        case 0: return "No days chosen"
        case 1: return "\(calendar.weekdaySymbols[days[0] - 1]) at \(time)"
        case 7: return "Every day at \(time)"
        default: return "\(days.map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ")) at \(time)"
        }
    }
    /// Weekdays in the order the user's calendar shows them.
    static var weekOrder: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    /// The repeating notifications for chosen days.
    var schedule: [String: DateComponents] {
        guard on, moment == .days else { return [:] }
        return Dictionary(uniqueKeysWithValues: weekdays.map { ("\(id).\($0)", DateComponents(hour: minutes / 60, minute: minutes % 60, weekday: $0)) })
    }

    /// Newer than the last one told about, and not long past.
    static func isNews(workoutEnd end: Date, lastTold: Date?, now: Date) -> Bool {
        end > lastTold ?? .distantPast && now.timeIntervalSince(end) < 6 * 3600
    }

    /// When to tell the user, or nil if the night is not over, was too short or is long past.
    static func morningTime(for asleep: [DateInterval], now: Date) -> Date? {
        var night: (end: Date, total: TimeInterval)?
        for piece in asleep.sorted(by: { $0.start < $1.start }) {
            if let current = night, piece.start.timeIntervalSince(current.end) <= 3 * 3600 {
                // The watch and the phone can both record the same hours.
                let new = max(0, piece.end.timeIntervalSince(max(piece.start, current.end)))
                night = (max(current.end, piece.end), current.total + new)
            } else {
                night = (piece.end, piece.duration)
            }
        }
        guard let night, night.total >= 3 * 3600, Calendar.current.isDate(night.end, inSameDayAs: now),
              now.timeIntervalSince(night.end) < 6 * 3600 else { return nil }
        return max(now, night.end + 20 * 60)
    }

    @MainActor
    func ask() {
        // In case the agent's app opens without the question filled in.
        UIPasteboard.general.string = question.trimmed
        UIApplication.shared.open(app.link(asking: question.trimmed))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The user's reports. They stay on the phone.
/// An agent cannot be woken over MCP; it only answers when asked. So the phone notifies, and a tap asks.
@MainActor
@Observable
final class Reports {
    static let shared = Reports()
    /// iOS keeps 64 waiting notifications for an app, and a report can use seven.
    static let limit = 9

    private(set) var all: [Report]
    private let defaults: UserDefaults
    private var center: UNUserNotificationCenter { .current() }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: "reports").flatMap { try? JSONDecoder().decode([Report].self, from: $0) } ?? Report.first
    }

    /// Adds the report, or replaces the one with the same id.
    func save(_ report: Report) {
        let old = all.first { $0.id == report.id }
        guard report != old else { return }
        if let index = all.firstIndex(where: { $0.id == report.id }) { all[index] = report } else { all.append(report) }
        if report.on, old?.on != true || old?.moment != report.moment {
            // Not about workouts already done.
            told(report, report.moment == .workout ? .now : nil)
        }
        store()
        schedule(report, keepWaiting: old?.moment == report.moment)
    }

    func delete(_ report: Report) {
        all.removeAll { $0.id == report.id }
        told(report, nil)
        store()
        var off = report
        off.on = false
        schedule(off)
    }

    /// False if the user does not allow notifications.
    func allowed() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    func scheduleAll() { all.forEach { schedule($0) } }

    private func schedule(_ report: Report, keepWaiting: Bool = true) {
        let wanted = AppModel.shared.signedIn ? report.schedule : [:]
        // The plain id belongs to a night that is waiting to be told about.
        let waiting = keepWaiting && report.on && report.moment == .sleep && AppModel.shared.signedIn
        let old = (1...7).map { "\(report.id).\($0)" }.filter { wanted[$0] == nil } + (waiting ? [] : [report.id])
        center.removePendingNotificationRequests(withIdentifiers: old)
        for (id, time) in wanted {
            center.add(request(id, report, UNCalendarNotificationTrigger(dateMatching: time, repeats: true)), withCompletionHandler: nil)
        }
    }

    /// Call after a sync, so the agent finds the data when it looks.
    func synced(_ kinds: Set<Kind>) async {
        let on = all.filter { $0.on && $0.needs.map(kinds.contains) == true }
        let nights = on.filter { $0.moment == .sleep }, workouts = on.filter { $0.moment == .workout }
        if !nights.isEmpty, let sleep = try? await Health.shared.recentSleep(), let time = Report.morningTime(for: sleep, now: .now) {
            for report in nights {
                // Once a day. Until it has fired, more sleep moves it.
                if let last = lastTold(report), Calendar.current.isDateInToday(last), last <= .now { continue }
                await tell(report, at: time, about: time)
            }
        }
        if !workouts.isEmpty, let end = try? await Health.shared.lastWorkoutEnd() {
            for report in workouts where Report.isNews(workoutEnd: end, lastTold: lastTold(report), now: .now) {
                await tell(report, at: .now, about: end)
            }
        }
    }

    private func tell(_ report: Report, at time: Date, about news: Date) async {
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, time.timeIntervalSinceNow), repeats: false)
        // Fails when notifications are off in Settings.
        guard (try? await center.add(request(report.id, report, trigger))) != nil else { return }
        told(report, news)
    }

    private func request(_ id: String, _ report: Report, _ trigger: UNNotificationTrigger) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = report.title
        content.body = switch report.moment {
        case .sleep: "Your night is ready. Tap to ask \(report.app.name)."
        case .workout: "Your workout is ready. Tap to ask \(report.app.name)."
        case .days: "Tap to ask \(report.app.name)."
        }
        content.sound = .default
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    /// The report a tapped notification belongs to.
    func report(for notification: String) -> Report? {
        all.first { $0.id == notification.split(separator: ".").first.map(String.init) }
    }

    private func store() { defaults.set(try? JSONEncoder().encode(all), forKey: "reports") }
    /// When a night was last told about, or the end of the last workout told about.
    private func lastTold(_ report: Report) -> Date? { defaults.object(forKey: "report.\(report.id).last") as? Date }
    private func told(_ report: Report, _ date: Date?) { defaults.set(date, forKey: "report.\(report.id).last") }
}
