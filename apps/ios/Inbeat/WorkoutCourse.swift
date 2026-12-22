import HealthKit

/// How a workout went: how hard it felt, and for runs the pace, power and cadence from start to end.
struct WorkoutCourse {
    /// A stretch of time in which something was counted or measured.
    struct Piece {
        let start: Date
        let end: Date
        let value: Double
    }
    let start: Date
    let end: Date
    /// 15 seconds, or longer for a long workout, so there are never more than 600 steps.
    let step: TimeInterval

    init(start: Date, end: Date) {
        self.start = start
        self.end = end
        step = max(1, (end.timeIntervalSince(start) / 600 / 15).rounded(.up)) * 15
    }
    private var count: Int { Int((end.timeIntervalSince(start) / step).rounded(.up)) }

    /// Shares each piece over the steps it lies in.
    func totals(_ pieces: [Piece]) -> [Double] {
        var totals = [Double](repeating: 0, count: count)
        for piece in pieces {
            let from = max(0, piece.start.timeIntervalSince(start)), to = min(end.timeIntervalSince(start), piece.end.timeIntervalSince(start))
            let length = piece.end.timeIntervalSince(piece.start)
            guard length > 0 else {
                if from < end.timeIntervalSince(start), piece.start >= start { totals[Int(from / step)] += piece.value }
                continue
            }
            var at = from
            while at < to {
                let index = Int(at / step), next = min(to, Double(index + 1) * step)
                totals[index] += piece.value * (next - at) / length
                at = next
            }
        }
        return totals
    }

    /// Seconds per kilometer; nil where the user hardly moved.
    func pace(_ distance: [Piece]) -> [Double?] {
        totals(distance).map { $0 / step < 0.5 ? nil : (step / $0 * 1000).rounded() }
    }
    func perMinute(_ counted: [Piece]) -> [Double?] {
        totals(counted).map { $0 == 0 ? nil : ($0 / step * 60).rounded() }
    }
    func average(_ measured: [Piece]) -> [Double?] {
        var sums = [(total: Double, count: Double)](repeating: (0, 0), count: count)
        for piece in measured where piece.start >= start && piece.start < end {
            let index = Int(piece.start.timeIntervalSince(start) / step)
            sums[index].total += piece.value
            sums[index].count += 1
        }
        return sums.map { $0.count == 0 ? nil : ($0.total / $0.count).rounded() }
    }

    /// Seconds each full kilometer took, without pauses.
    static func kilometers(_ distance: [Piece], pauses: [DateInterval]) -> [Double] {
        func paused(before date: Date) -> TimeInterval {
            pauses.reduce(0) { $0 + max(0, min(date, $1.end).timeIntervalSince($1.start)) }
        }
        let pieces = distance.sorted { $0.start < $1.start }
        guard let first = pieces.first?.start else { return [] }
        var found: [Double] = [], covered = 0.0, last = first
        for piece in pieces where piece.value > 0 {
            while covered + piece.value >= Double(found.count + 1) * 1000 {
                let share = (Double(found.count + 1) * 1000 - covered) / piece.value
                let at = piece.start + piece.end.timeIntervalSince(piece.start) * share
                found.append((at.timeIntervalSince(last) - paused(before: at) + paused(before: last)).rounded())
                last = at
            }
            covered += piece.value
        }
        return found
    }

    // MARK: Reading Health

    static func read(_ workout: HKWorkout, from store: HKHealthStore) async throws -> [String: JSONValue] {
        var data: [String: JSONValue] = [:]
        if #available(iOS 18, *) {
            for (key, id) in [("effort", HKQuantityTypeIdentifier.workoutEffortScore), ("estimated_effort", .estimatedWorkoutEffortScore)] {
                let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
                let score = try await optional {
                    try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: related)],
                                                      sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1).result(for: store).first
                }
                if let score { data[key] = .number(score.quantity.doubleValue(for: .appleEffortScore())) }
            }
        }
        guard workout.workoutActivityType == .running, workout.duration > 0 else { return data }

        let course = WorkoutCourse(start: workout.startDate, end: workout.endDate)
        func pieces(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) async throws -> [Piece] {
            try await optional {
                // Health packs the readings of a workout into series; this opens them.
                let query = HKQuantitySeriesSampleQueryDescriptor(
                    predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForObjects(from: workout)),
                    options: .orderByQuantitySampleStartDate)
                var found: [Piece] = []
                for try await one in query.results(for: store) {
                    found.append(Piece(start: one.dateInterval.start, end: one.dateInterval.end, value: one.quantity.doubleValue(for: unit)))
                }
                return found
            } ?? []
        }
        let distance = try await pieces(.distanceWalkingRunning, .meter())
        let steps = try await pieces(.stepCount, .count())
        let power = try await pieces(.runningPower, .watt())
        if !distance.isEmpty {
            data["kilometer_seconds"] = .numbers(kilometers(distance, pauses: pauses(workout)))
            data["pace_seconds_per_km"] = .numbers(course.pace(distance))
        }
        if !steps.isEmpty { data["cadence_steps_per_minute"] = .numbers(course.perMinute(steps)) }
        if !power.isEmpty { data["power_watts"] = .numbers(course.average(power)) }
        if !distance.isEmpty || !steps.isEmpty || !power.isEmpty { data["step_seconds"] = .number(course.step) }
        return data
    }

    /// Nothing of this kind, or never asked for, is no reason to hold back the workout.
    private static func optional<Value>(_ read: () async throws -> Value?) async throws -> Value? {
        do { return try await read() } catch let error as HKError where error.code == .errorNoData || error.code == .errorAuthorizationNotDetermined || error.code == .errorAuthorizationDenied {
            return nil
        }
    }

    private static func pauses(_ workout: HKWorkout) -> [DateInterval] {
        var found: [DateInterval] = [], since: Date?
        for event in workout.workoutEvents ?? [] {
            switch event.type {
            case .pause, .motionPaused: since = since ?? event.dateInterval.start
            case .resume, .motionResumed:
                if let start = since, event.dateInterval.start > start { found.append(DateInterval(start: start, end: event.dateInterval.start)) }
                since = nil
            default: break
            }
        }
        return found
    }
}
