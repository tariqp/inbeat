import WorkoutKit
import HealthKit
import XCTest
@testable import Inbeat

final class InbeatTests: XCTestCase {
    func testServerAddress() {
        XCTAssertEqual(Server.parse(" Health.Example.com/ ")?.absoluteString, "https://health.example.com")
        XCTAssertEqual(Server.parse("https://a.example:443/mcp")?.absoluteString, "https://a.example")
        XCTAssertEqual(Server.parse("http://192.168.1.5:3000")?.absoluteString, "http://192.168.1.5:3000")
        XCTAssertNil(Server.parse("http://health.example.com"), "Health data never crosses the internet unencrypted")
        XCTAssertNil(Server.parse("http://10.evil.example"))
        XCTAssertNil(Server.parse(""))
    }

    func testConsentKeepsTheWordsShown() throws {
        let words = Consent.Words(server: "health.example.com")
        let data = try JSONEncoder().encode(Consent(kinds: [.sleep, .workout], allowSend: false, words: words))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(sent["kinds"] as? [String], ["workout", "sleep"])
        XCTAssertEqual(sent["allow_send"] as? Bool, false)
        let text = try XCTUnwrap(sent["text"] as? String)
        for shown in [words.destination, words.agents, words.send, words.sendDetail, words.change] { XCTAssertTrue(text.contains(shown)) }
        XCTAssertTrue(words.destination.contains("health.example.com. "))
    }

    func testNonceMatchesTheServer() {
        // Same as nonceFor in server/src/identity.ts.
        XCTAssertEqual(Crypto.sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testIntervalsBecomeAWatchWorkout() throws {
        let json = """
        {"name":"6 × 800 m","date":"2026-12-24","time":"09:00","sport":"running","location":"outdoor","warmup":{"duration_seconds":600},
         "blocks":[{"repeat":6,"steps":[{"type":"work","distance_meters":800,"pace_seconds_per_km":{"fastest":245,"slowest":255}},
         {"type":"recovery","duration_seconds":120}]}],"cooldown":{"duration_seconds":600}}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let plan = try decoder.decode(Plan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.allSteps.count, 14)
        XCTAssertEqual(plan.blocks[0].steps[0].targetText, "4:05–4:15 /km")

        let id = UUID()
        let result = try plan.workoutPlan(id: id)
        XCTAssertEqual(result.id, id)
        guard case .custom(let workout) = result.workout else { return XCTFail("Expected a custom workout") }
        XCTAssertEqual(workout.blocks[0].iterations, 6)
        XCTAssertEqual(workout.blocks[0].steps[0].step.goal, .distance(800, .meters))
        XCTAssertEqual(workout.blocks[0].steps[1].purpose, .recovery)
        XCTAssertNotNil(workout.blocks[0].steps[0].step.alert)
    }

    func testBigSyncsAreSplit() {
        let samples = (0..<4500).map { Sample(id: "\($0)", kind: .hrv, start: .now, end: .now, value: 1) }
        let parts = SyncBody(samples: samples, deleted: ["x"]).parts(of: 4000)
        XCTAssertEqual(parts.map(\.samples.count), [4000, 500])
        XCTAssertEqual(parts.map(\.deleted.count), [1, 0])
    }

    func testHeartRateIsPackedByHour() {
        let start = Date(timeIntervalSince1970: 7200)
        let packed = HeartRate(from: start, to: start + 7200, readings: [(start, 60), (start + 90.7, 61.26), (start + 3600, 70)])
        XCTAssertEqual(packed.hours, [.init(start: 7_200_000, readings: [0, 60, 90, 61.3]), .init(start: 10_800_000, readings: [0, 70])])
    }

    func testChangedHoursAreJoined() {
        func hour(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 3600) }
        let joined = HeartRate.stretches([hour(5), hour(1), hour(100)])
        XCTAssertEqual(joined, [DateInterval(start: hour(1), end: hour(6)), DateInterval(start: hour(100), end: hour(101))])
        let quarter = HeartRate.stretches(Set((0..<2160).map { hour(Double($0)) }))
        XCTAssertTrue(quarter.allSatisfy { $0.duration <= 15 * 86_400 })
        XCTAssertEqual(quarter.reduce(0) { $0 + $1.duration }, 2160 * 3600, "Every hour once")
    }

    func testMorningReportWaitsForTheWholeNight() {
        let midnight = Calendar.current.startOfDay(for: .now)
        func at(_ hour: Double) -> Date { midnight + hour * 3600 }
        func ready(_ sleep: [(Double, Double)], now: Double) -> Date? {
            Report.morningTime(for: sleep.map { DateInterval(start: at($0.0), end: at($0.1)) }, now: at(now))
        }
        XCTAssertEqual(ready([(-1, 3), (3.2, 7)], now: 7.1), at(7) + 20 * 60, "Waits in case you fall asleep again")
        XCTAssertEqual(ready([(-1, 7)], now: 9), at(9), "Synced late: at once")
        XCTAssertNil(ready([(-1, 1)], now: 2), "Too short to be the night")
        XCTAssertNil(ready([(-1, 7)], now: 15), "Not in the afternoon")
        XCTAssertNil(ready([(-1, 7), (13, 14)], now: 14.2), "A nap is not a night")
        XCTAssertNil(ready([], now: 8))
    }

    func testPromptGoesIntoTheLink() {
        let url = AgentApp.claude.link(asking: "How did I sleep? 7 & 8 + more")
        XCTAssertEqual(url.absoluteString, "https://claude.ai/new?q=How%20did%20I%20sleep?%207%20%26%208%20%2B%20more")
        XCTAssertEqual(AgentApp.allCases.map { $0.link(asking: "a b").absoluteString }, [
            "https://claude.ai/new?q=a%20b", "https://chatgpt.com/?q=a%20b", "https://chat.mistral.ai/chat?q=a%20b",
            "https://www.perplexity.ai/search?q=a%20b", "https://grok.com/?q=a%20b",
        ])
    }

    func testAKnownAgentHasItsNameAndLogo() {
        func agent(_ brand: String?) -> API.Agent {
            .init(id: "1", name: "mistral-mcp-client", brand: brand, canSend: false, lastAction: nil, lastUsedAt: nil)
        }
        XCTAssertEqual(agent("mistral").title, "Vibe")
        for brand in [nil, "new"] {
            XCTAssertEqual(agent(brand).title, "mistral-mcp-client")
            XCTAssertNil(agent(brand).logo)
        }
        for app in AgentApp.allCases {
            XCTAssertEqual(agent(app.rawValue).title, app.name)
            XCTAssertNotNil(UIImage(named: app.logo), app.rawValue)
        }
    }

    func testAWorkoutIsToldOnce() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(Report.isNews(workoutEnd: now - 600, lastTold: now - 90_000, now: now))
        XCTAssertFalse(Report.isNews(workoutEnd: now - 600, lastTold: now - 600, now: now), "Already told")
        XCTAssertFalse(Report.isNews(workoutEnd: now - 7 * 3600, lastTold: nil, now: now), "Synced long after")
    }

    @MainActor
    func testReportsAreKeptAndCanBeChanged() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "reports-test"))
        defaults.removePersistentDomain(forName: "reports-test")
        let reports = Reports(defaults: defaults)
        XCTAssertEqual(reports.all.map(\.id), ["morning", "workout", "week"])

        var mine = Report(name: " Race check ", weekdays: [2, 5], minutes: 7 * 60 + 30, app: .mistral, question: "Am I ready?")
        XCTAssertTrue(mine.isComplete)
        XCTAssertTrue(mine.schedule.isEmpty, "Off")
        mine.on = true
        XCTAssertEqual(mine.schedule["\(mine.id).5"], DateComponents(hour: 7, minute: 30, weekday: 5))
        XCTAssertEqual(mine.schedule.count, 2)
        reports.save(mine)
        reports.delete(Report.first[0])
        var workout = Report.first[1]
        workout.name = "Run review"
        reports.save(workout)

        let again = Reports(defaults: defaults)
        XCTAssertEqual(again.all.map(\.title), ["Run review", "Your week", "Race check"])
        XCTAssertEqual(again.report(for: "\(mine.id).2"), mine)
        XCTAssertNil(again.report(for: "morning"))
        again.delete(mine)

        mine.weekdays = []
        XCTAssertFalse(mine.isComplete)
    }

    func testEveryKindIsOnTheSharingPageOnce() {
        XCTAssertEqual(Kind.groups.flatMap(\.kinds).map(\.rawValue).sorted(), Kind.allCases.map(\.rawValue).sorted())
        XCTAssertEqual(Kind.bloodOxygen.value(of: HKQuantity(unit: .percent(), doubleValue: 0.97)), 97, accuracy: 0.001)
        for kind in Kind.allCases { if let type = kind.type as? HKQuantityType { XCTAssertTrue(type.is(compatibleWith: kind.unit), kind.rawValue) } }
    }

    func testTheCourseOfARun() {
        let start = Date(timeIntervalSince1970: 0)
        func piece(_ from: Double, _ to: Double, _ value: Double) -> WorkoutCourse.Piece { .init(start: start + from, end: start + to, value: value) }
        let course = WorkoutCourse(start: start, end: start + 45)
        XCTAssertEqual(course.step, 15)
        // 4 m/s for half a minute, handed over as one piece, then standing.
        XCTAssertEqual(course.pace([piece(0, 30, 120)]), [250, 250, nil])
        XCTAssertEqual(course.perMinute([piece(0, 15, 45)]), [180, nil, nil])
        XCTAssertEqual(course.average([piece(1, 1, 200), piece(2, 2, 300), piece(44, 44, 100), piece(45, 45, 9)]), [250, nil, 100])
        XCTAssertEqual(WorkoutCourse(start: start, end: start + 4 * 3600).step, 30)

        let pause = DateInterval(start: start + 300, end: start + 360)
        XCTAssertEqual(WorkoutCourse.kilometers([piece(0, 300, 1000), piece(360, 660, 1200)], pauses: [pause]), [300, 250])
    }

    /// Health stops the app when a query is put together wrongly, before it looks at permissions.
    func testHealthAcceptsTheQueries() async {
        let health = Health.shared
        for sport in [HKWorkoutActivityType.running, .cycling] {
            let workout = HKWorkout(activityType: sport, start: .now - 600, end: .now)
            _ = try? await WorkoutCourse.read(workout, from: health.store)
        }
        _ = try? await health.recentWorkouts()
        _ = try? await health.lastWorkoutEnd()
        _ = try? await health.recentSleep()
    }
}
