import Foundation
import HealthKit
import WorkoutKit

/// A workout an agent sent. Same shape as planSchema in server/src/plan.ts.
struct Plan: Decodable, Equatable {
    struct Range: Decodable, Equatable { let fastest: Double; let slowest: Double }
    struct HeartRate: Decodable, Equatable { let min: Double; let max: Double }
    struct Step: Decodable, Equatable {
        var type: String?
        var durationSeconds: Double?
        var distanceMeters: Double?
        var paceSecondsPerKm: Range?
        var heartRateBpm: HeartRate?
    }
    struct Block: Decodable, Equatable { let `repeat`: Int; let steps: [Step] }

    let name: String
    let date: String
    let time: String
    let sport: String
    let location: String
    var warmup: Step?
    let blocks: [Block]
    var cooldown: Step?
}

struct PlannedWorkout: Decodable, Identifiable, Equatable {
    let id: String
    let agent: String
    let status: String
    let error: String?
    let plan: Plan
}

struct UnsupportedWorkout: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

extension Plan {
    var activity: HKWorkoutActivityType {
        switch sport {
        case "cycling": .cycling
        case "walking": .walking
        case "hiking": .hiking
        default: .running
        }
    }

    var dateComponents: DateComponents? {
        let day = date.split(separator: "-").compactMap { Int($0) }, clock = time.split(separator: ":").compactMap { Int($0) }
        guard day.count == 3, clock.count == 2 else { return nil }
        return DateComponents(year: day[0], month: day[1], day: day[2], hour: clock[0], minute: clock[1])
    }

    func workoutPlan(id: UUID) throws -> WorkoutPlan {
        guard CustomWorkout.supportsActivity(activity) else { throw UnsupportedWorkout("Apple Watch cannot run a custom \(sport) workout.") }
        let place: HKWorkoutSessionLocationType = location == "indoor" ? .indoor : .outdoor

        func parts(_ step: Step) throws -> (WorkoutGoal, (any WorkoutAlert)?) {
            var goal = WorkoutGoal.open
            if let seconds = step.durationSeconds { goal = .time(seconds, .seconds) }
            if let meters = step.distanceMeters { goal = .distance(meters, .meters) }
            guard CustomWorkout.supportsGoal(goal, activity: activity, location: place) else {
                throw UnsupportedWorkout("Apple Watch does not support this goal for \(location) \(sport).")
            }
            var alert: (any WorkoutAlert)?
            if let pace = step.paceSecondsPerKm {
                alert = .speed(1000 / pace.slowest...1000 / pace.fastest, unit: .metersPerSecond)
            } else if let heart = step.heartRateBpm {
                alert = .heartRate(heart.min...heart.max)
            }
            if let alert, !CustomWorkout.supportsAlert(alert, activity: activity, location: place) {
                throw UnsupportedWorkout("Apple Watch does not support this target for \(location) \(sport).")
            }
            return (goal, alert)
        }
        func single(_ step: Step?) throws -> WorkoutStep? {
            guard let step else { return nil }
            let (goal, alert) = try parts(step)
            return WorkoutStep(goal: goal, alert: alert)
        }
        let workout = CustomWorkout(
            activity: activity, location: place, displayName: name,
            warmup: try single(warmup),
            blocks: try blocks.map { block in
                IntervalBlock(steps: try block.steps.map { step in
                    let (goal, alert) = try parts(step)
                    return IntervalStep(step.type == "recovery" ? .recovery : .work, goal: goal, alert: alert)
                }, iterations: block.repeat)
            },
            cooldown: try single(cooldown))
        return WorkoutPlan(.custom(workout), id: id)
    }
}

/// Puts agents' workouts into the Workout app on the watch.
enum Watch {
    private static var scheduler: WorkoutScheduler { .shared }

    static func authorize() async -> Bool {
        guard WorkoutScheduler.isSupported else { return false }
        return await scheduler.requestAuthorization() == .authorized
    }

    /// Brings the watch in line with the server and returns what is planned.
    static func sync(with api: API) async throws -> [PlannedWorkout] {
        let planned: [PlannedWorkout] = try await api.get("workouts")
        guard WorkoutScheduler.isSupported else { return planned }
        let allowed = await scheduler.authorizationState == .authorized
        var changed = false
        for workout in planned {
            switch workout.status {
            case "removing":
                await remove(workout.id)
                try await api.call("DELETE", "workouts/\(workout.id)")
                changed = true
            case "waiting" where allowed:
                var error: String?
                do { try await schedule(workout) } catch let problem { error = problem.localizedDescription }
                var body = ["status": error == nil ? "on_watch" : "failed"]
                body["error"] = error
                try await api.call("PATCH", "workouts/\(workout.id)", body)
                changed = true
            default: break
            }
        }
        return changed ? try await api.get("workouts") : planned
    }

    static func remove(_ id: String) async {
        for scheduled in await scheduler.scheduledWorkouts where scheduled.plan.id.uuidString.lowercased() == id.lowercased() {
            await scheduler.remove(scheduled.plan, at: scheduled.date)
        }
    }

    private static func schedule(_ workout: PlannedWorkout) async throws {
        guard let id = UUID(uuidString: workout.id), var date = workout.plan.dateComponents, let moment = Calendar.current.date(from: date) else {
            throw UnsupportedWorkout("The workout's date could not be read.")
        }
        if moment <= .now {
            // Synced late, but still the right day: offer it now.
            guard Calendar.current.isDateInToday(moment) else { throw UnsupportedWorkout("The day had passed before the phone could sync.") }
            date = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: .now.addingTimeInterval(120))
        }
        let scheduled = await scheduler.scheduledWorkouts
        if scheduled.contains(where: { $0.plan.id == id }) { return }
        if scheduled.count >= WorkoutScheduler.maxAllowedScheduledWorkoutCount {
            throw UnsupportedWorkout("The watch already holds as many workouts as it can.")
        }
        await scheduler.schedule(try workout.plan.workoutPlan(id: id), at: date)
        guard await scheduler.scheduledWorkouts.contains(where: { $0.plan.id == id }) else {
            throw UnsupportedWorkout("The Workout app did not accept this workout.")
        }
    }
}
