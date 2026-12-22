import UIKit
import UserNotifications

/// The agent apps a report can open.
enum AgentApp: String, CaseIterable, Identifiable {
    case claude, chatgpt
    var id: String { rawValue }
    var name: String { self == .claude ? "Claude" : "ChatGPT" }

    static let key = "report.app"
    static var chosen: AgentApp { UserDefaults.standard.string(forKey: key).flatMap(AgentApp.init) ?? .claude }

    func link(asking question: String) -> URL {
        var parts = URLComponents(string: self == .claude ? "https://claude.ai/new" : "https://chatgpt.com/")!
        parts.queryItems = [URLQueryItem(name: "q", value: question)]
        // A plain + would arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}

/// Tells the user when there is something new to look at, and opens their agent with the question they chose.
/// An agent cannot be woken over MCP; it only answers when asked. So the phone does the asking.
enum Report: String, CaseIterable, Identifiable {
    case morning, workout, week
    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: "Morning"
        case .workout: "After a workout"
        case .week: "Your week"
        }
    }
    var icon: String {
        switch self {
        case .morning: "sunrise"
        case .workout: "figure.run"
        case .week: "calendar"
        }
    }
    var when: String {
        switch self {
        case .morning: "When your sleep is ready"
        case .workout: "When a workout has synced"
        case .week: "Once a week, at a time you choose"
        }
    }
    /// The Health data without which it has nothing to say.
    var needs: Kind? {
        switch self {
        case .morning: .sleep
        case .workout: .workout
        case .week: nil
        }
    }
    var suggestion: String {
        switch self {
        case .morning: """
            Use inbeat to look at last night's sleep, my resting heart rate and HRV, and my training this week. \
            Compare them with my last 30 days. Give me a short report and one suggestion for today.
            """
        case .workout: """
            Use inbeat to look at my latest workout, with my heart rate during it. \
            Compare it with similar workouts from the last 60 days. Tell me briefly what went well and how much rest I need.
            """
        case .week: """
            Use inbeat to look at my training, sleep, resting heart rate and HRV this week. \
            Compare them with the four weeks before. Give me a short summary and a plan for next week.
            """
        }
    }
    private var message: String {
        switch self {
        case .morning: "Your night is ready"
        case .workout: "Your workout is ready"
        case .week: "Your week is ready"
        }
    }

    var onKey: String { "report.\(rawValue).on" }
    var questionKey: String { "report.\(rawValue).question" }
    /// When the last one was sent, or for workouts, the end of the last one told about.
    private var lastKey: String { "report.\(rawValue).last" }
    /// Weekday, 1 is Sunday, and minutes after midnight.
    static let weekdayKey = "report.week.weekday", minutesKey = "report.week.minutes"
    static let defaultWeekday = 1, defaultMinutes = 18 * 60

    private static var defaults: UserDefaults { .standard }
    private var isOn: Bool { Self.defaults.bool(forKey: onKey) }

    /// False if the user does not allow notifications.
    func turnOn() async -> Bool {
        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return false }
        if self == .workout { Self.defaults.set(Date.now, forKey: lastKey) } // Not about workouts already done.
        if self == .week { await Self.scheduleWeek() }
        return true
    }

    func turnOff() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [rawValue])
    }

    static func scheduleWeek() async {
        let minutes = defaults.object(forKey: minutesKey) as? Int ?? defaultMinutes
        let weekday = defaults.object(forKey: weekdayKey) as? Int ?? defaultWeekday
        let time = DateComponents(hour: minutes / 60, minute: minutes % 60, weekday: weekday)
        _ = await Report.week.notify(UNCalendarNotificationTrigger(dateMatching: time, repeats: true))
    }

    /// Call after a sync, so the agent finds the data when it looks.
    static func synced(_ kinds: Set<Kind>) async {
        if kinds.contains(.sleep), Report.morning.isOn { await Report.morning.nightSynced() }
        if kinds.contains(.workout), Report.workout.isOn { await Report.workout.workoutSynced() }
    }

    private func nightSynced() async {
        guard let sleep = try? await Health.shared.recentSleep(), let time = Self.morningTime(for: sleep, now: .now) else { return }
        // Once a day. Until it has fired, more sleep moves it.
        if let last = Self.defaults.object(forKey: lastKey) as? Date, Calendar.current.isDateInToday(last), last <= .now { return }
        if await notify(UNTimeIntervalNotificationTrigger(timeInterval: max(1, time.timeIntervalSinceNow), repeats: false)) {
            Self.defaults.set(time, forKey: lastKey)
        }
    }

    private func workoutSynced() async {
        guard let end = try? await Health.shared.lastWorkoutEnd(),
              Self.isNews(workoutEnd: end, lastTold: Self.defaults.object(forKey: lastKey) as? Date, now: .now) else { return }
        if await notify(nil) { Self.defaults.set(end, forKey: lastKey) }
    }

    /// Newer than the last one told about, and not long past.
    static func isNews(workoutEnd end: Date, lastTold: Date?, now: Date) -> Bool {
        end > lastTold ?? .distantPast && now.timeIntervalSince(end) < 6 * 3600
    }

    private func notify(_ trigger: UNNotificationTrigger?) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = message
        content.body = "Tap to get your report."
        content.sound = .default
        // Fails when notifications are off in Settings.
        return (try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: rawValue, content: content, trigger: trigger))) != nil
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
        let written = Self.defaults.string(forKey: questionKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let question = written.isEmpty ? suggestion : written
        // In case the agent's app opens without the question filled in.
        UIPasteboard.general.string = question
        UIApplication.shared.open(AgentApp.chosen.link(asking: question))
    }
}
