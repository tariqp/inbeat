import UIKit
import UserNotifications

/// Tells the user when last night has reached the server, and opens their agent with the question they chose.
/// An agent cannot be woken over MCP; it only answers when asked. So the phone does the asking.
@MainActor
enum MorningReport {
    enum App: String, CaseIterable, Identifiable {
        case claude, chatgpt
        var id: String { rawValue }
        var name: String { self == .claude ? "Claude" : "ChatGPT" }

        nonisolated func link(asking question: String) -> URL {
            var parts = URLComponents(string: self == .claude ? "https://claude.ai/new" : "https://chatgpt.com/")!
            parts.queryItems = [URLQueryItem(name: "q", value: question)]
            // A plain + would arrive as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return parts.url!
        }
    }

    nonisolated static let onKey = "report.on", appKey = "report.app", questionKey = "report.question"
    nonisolated static let notification = "morning-report"
    nonisolated static let suggestion = """
    Use inbeat to look at last night's sleep, my resting heart rate and HRV, and my training this week. \
    Compare them with my last 30 days. Give me a short report and one suggestion for today.
    """
    private static let timeKey = "report.time"
    private static var defaults: UserDefaults { .standard }

    static func turnOn() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func turnOff() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notification])
    }

    /// Call after sleep has been sent, so the agent finds the night when it looks.
    static func sleepSynced() async {
        guard defaults.bool(forKey: onKey), let sleep = try? await Health.shared.recentSleep(), let time = time(for: sleep, now: .now) else { return }
        // Once a day. Until it has fired, more sleep moves it.
        if let last = defaults.object(forKey: timeKey) as? Date, Calendar.current.isDateInToday(last), last <= .now { return }
        let content = UNMutableNotificationContent()
        content.title = "Your night is ready"
        content.body = "Tap to ask \(app.name) for your report."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, time.timeIntervalSinceNow), repeats: false)
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notification, content: content, trigger: trigger))
            defaults.set(time, forKey: timeKey)
        } catch {} // Notifications are off in Settings.
    }

    /// When to tell the user, or nil if the night is not over, was too short or is long past.
    nonisolated static func time(for asleep: [DateInterval], now: Date) -> Date? {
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

    static var app: App { defaults.string(forKey: appKey).flatMap(App.init) ?? .claude }

    static func ask() {
        let written = defaults.string(forKey: questionKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let question = written.isEmpty ? suggestion : written
        // In case the agent's app opens without the question filled in.
        UIPasteboard.general.string = question
        UIApplication.shared.open(app.link(asking: question))
    }
}
