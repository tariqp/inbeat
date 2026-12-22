import Foundation
import HealthKit

/// The kinds of Health data the user can share. Raw values are the server's names.
enum Kind: String, CaseIterable, Identifiable {
    case workout, heartRateRecovery = "heart_rate_recovery", vo2Max = "vo2_max"
    case sleep, heartRate = "heart_rate", restingHeartRate = "resting_heart_rate", hrv
    case respiratoryRate = "respiratory_rate", wristTemperature = "wrist_temperature", bloodOxygen = "blood_oxygen"
    case steps, distance, flightsClimbed = "flights_climbed", activeEnergy = "active_energy"
    case exerciseTime = "exercise_time", daylightTime = "daylight_time"
    case weight, bodyFat = "body_fat"

    var id: String { rawValue }

    /// How the sharing page groups them.
    static let groups: [(title: String, kinds: [Kind])] = [
        ("Training", [.workout, .heartRateRecovery, .vo2Max]),
        ("Sleep and recovery", [.sleep, .heartRate, .restingHeartRate, .hrv, .respiratoryRate, .wristTemperature, .bloodOxygen]),
        ("Every day", [.steps, .distance, .flightsClimbed, .activeEnergy, .exerciseTime, .daylightTime]),
        ("Body", [.weight, .bodyFat]),
    ]

    var title: String { looks.title }
    var icon: String { looks.icon }
    private var looks: (title: String, icon: String) {
        switch self {
        case .workout: ("Workouts", "figure.run")
        case .heartRateRecovery: ("Heart rate recovery", "arrow.down.heart")
        case .vo2Max: ("VO₂ max", "lungs")
        case .sleep: ("Sleep", "moon")
        case .heartRate: ("Heart rate", "heart")
        case .restingHeartRate: ("Resting heart rate", "bed.double")
        case .hrv: ("Heart rate variability", "waveform.path.ecg")
        case .respiratoryRate: ("Respiratory rate", "wind")
        case .wristTemperature: ("Wrist temperature", "thermometer.medium")
        case .bloodOxygen: ("Blood oxygen", "drop")
        case .steps: ("Steps", "shoeprints.fill")
        case .distance: ("Walking and running distance", "point.topleft.down.to.point.bottomright.curvepath")
        case .flightsClimbed: ("Flights climbed", "figure.stairs")
        case .activeEnergy: ("Active energy", "flame")
        case .exerciseTime: ("Exercise time", "timer")
        case .daylightTime: ("Time in daylight", "sun.max")
        case .weight: ("Weight", "scalemass")
        case .bodyFat: ("Body fat", "percent")
        }
    }
    var type: HKSampleType {
        switch self {
        case .workout: .workoutType()
        case .sleep: HKCategoryType(.sleepAnalysis)
        case .heartRateRecovery: HKQuantityType(.heartRateRecoveryOneMinute)
        case .vo2Max: HKQuantityType(.vo2Max)
        case .heartRate: HKQuantityType(.heartRate)
        case .restingHeartRate: HKQuantityType(.restingHeartRate)
        case .hrv: HKQuantityType(.heartRateVariabilitySDNN)
        case .respiratoryRate: HKQuantityType(.respiratoryRate)
        case .wristTemperature: HKQuantityType(.appleSleepingWristTemperature)
        case .bloodOxygen: HKQuantityType(.oxygenSaturation)
        case .steps: HKQuantityType(.stepCount)
        case .distance: HKQuantityType(.distanceWalkingRunning)
        case .flightsClimbed: HKQuantityType(.flightsClimbed)
        case .activeEnergy: HKQuantityType(.activeEnergyBurned)
        case .exerciseTime: HKQuantityType(.appleExerciseTime)
        case .daylightTime: HKQuantityType(.timeInDaylight)
        case .weight: HKQuantityType(.bodyMass)
        case .bodyFat: HKQuantityType(.bodyFatPercentage)
        }
    }
    var unit: HKUnit {
        switch self {
        case .heartRate, .restingHeartRate, .heartRateRecovery, .respiratoryRate: .count().unitDivided(by: .minute())
        case .hrv: .secondUnit(with: .milli)
        case .vo2Max: HKUnit(from: "ml/kg*min")
        case .wristTemperature: .degreeCelsius()
        case .bloodOxygen, .bodyFat: .percent()
        case .distance: .meter()
        case .activeEnergy: .kilocalorie()
        case .exerciseTime, .daylightTime: .minute()
        case .weight: .gramUnit(with: .kilo)
        case .workout, .sleep, .steps, .flightsClimbed: .count()
        }
    }
    /// As the server wants it. Health writes 97 percent as 0.97.
    func value(of quantity: HKQuantity) -> Double {
        quantity.doubleValue(for: unit) * (unit == .percent() ? 100 : 1)
    }
    /// The phone and the watch both count these, so Health adds them up per day without double counting.
    var isDailyTotal: Bool {
        [.steps, .distance, .flightsClimbed, .activeEnergy, .exerciseTime, .daylightTime].contains(self)
    }
    /// How far back the first sync goes.
    var historyDays: Int { [.workout, .sleep, .vo2Max, .weight, .bodyFat].contains(self) ? 365 : 90 }
}

enum JSONValue: Encodable, Equatable {
    case text(String), number(Double), numbers([Double?])
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .numbers(let values): try container.encode(values)
        }
    }
}

struct Sample: Encodable {
    let id: String
    let kind: String
    let start: Int64
    let end: Int64
    var value: Double?
    var data: [String: JSONValue]?

    init(id: String, kind: Kind, start: Date, end: Date, value: Double? = nil, data: [String: JSONValue]? = nil) {
        self.id = id
        self.kind = kind.rawValue
        self.start = Int64(start.timeIntervalSince1970 * 1000)
        self.end = Int64(end.timeIntervalSince1970 * 1000)
        self.value = value
        self.data = data
    }

    init?(_ sample: HKSample, kind: Kind) {
        let id = sample.uuid.uuidString
        switch sample {
        case let quantity as HKQuantitySample:
            self.init(id: id, kind: kind, start: sample.startDate, end: sample.endDate, value: kind.value(of: quantity.quantity))
        case let sleep as HKCategorySample:
            guard let stage = Self.stage(sleep.value) else { return nil }
            self.init(id: id, kind: kind, start: sample.startDate, end: sample.endDate, data: ["stage": .text(stage)])
        case let workout as HKWorkout:
            self.init(id: id, kind: kind, start: sample.startDate, end: sample.endDate, data: Self.details(workout))
        default:
            return nil
        }
    }

    private static func stage(_ value: Int) -> String? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .asleepDeep: "deep"
        case .asleepCore: "core"
        case .asleepREM: "rem"
        case .asleepUnspecified: "asleep"
        case .awake: "awake"
        default: nil // Time in bed says nothing about sleep.
        }
    }

    private static func details(_ workout: HKWorkout) -> [String: JSONValue] {
        var data: [String: JSONValue] = [
            "sport": .text(sport(workout.workoutActivityType)),
            "duration_seconds": .number(workout.duration.rounded()),
            "source": .text(String(workout.sourceRevision.source.name.prefix(100))),
        ]
        func add(_ key: String, _ quantity: HKQuantity?, _ unit: HKUnit) {
            if let quantity { data[key] = .number(quantity.doubleValue(for: unit).rounded()) }
        }
        let distances: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
        add("distance_meters", distances.lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity() }.first, .meter())
        add("active_energy_kcal", workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity(), .kilocalorie())
        let heart = workout.statistics(for: HKQuantityType(.heartRate))
        add("average_heart_rate", heart?.averageQuantity(), Kind.heartRate.unit)
        add("max_heart_rate", heart?.maximumQuantity(), Kind.heartRate.unit)
        return data
    }

    private static func sport(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "running"
        case .cycling: "cycling"
        case .walking: "walking"
        case .hiking: "hiking"
        case .swimming: "swimming"
        case .rowing: "rowing"
        case .yoga: "yoga"
        case .pilates: "pilates"
        case .elliptical: "elliptical"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength"
        case .coreTraining: "core"
        case .highIntensityIntervalTraining: "hiit"
        case .soccer: "football"
        case .basketball: "basketball"
        case .tennis: "tennis"
        case .crossCountrySkiing: "cross_country_skiing"
        case .downhillSkiing: "downhill_skiing"
        default: "other_\(type.rawValue)"
        }
    }
}

struct SyncBody: Encodable {
    var timezone = TimeZone.current.identifier
    var samples: [Sample] = []
    var deleted: [String] = []
    var heart_rate: HeartRate?
}

/// Whole hours of heart rate. They replace what the server had between from and to, so sending twice is harmless.
struct HeartRate: Encodable, Equatable {
    struct Hour: Encodable, Equatable {
        let start: Int64
        /// Second of the hour, bpm, second, bpm, …
        var readings: [Double]
    }
    static let hour: TimeInterval = 3600
    let from: Int64
    let to: Int64
    var hours: [Hour]

    init(from: Date, to: Date, readings: [(at: Date, bpm: Double)]) {
        func milliseconds(_ seconds: TimeInterval) -> Int64 { Int64(seconds) * 1000 }
        var found: [Hour] = []
        for (at, bpm) in readings {
            let start = Self.floor(at).timeIntervalSince1970
            if found.last?.start != milliseconds(start) { found.append(Hour(start: milliseconds(start), readings: [])) }
            guard found[found.count - 1].readings.count < 7200 else { continue }
            found[found.count - 1].readings += [(at.timeIntervalSince1970 - start).rounded(.down), (bpm * 10).rounded() / 10]
        }
        self.from = milliseconds(from.timeIntervalSince1970)
        self.to = milliseconds(to.timeIntervalSince1970)
        hours = found
    }

    static func floor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / hour).rounded(.down) * hour)
    }

    /// Joins changed hours into stretches of at most two weeks, one request each.
    static func stretches(_ hours: Set<Date>) -> [DateInterval] {
        var found: [DateInterval] = []
        for start in hours.sorted() {
            if let last = found.last, start.timeIntervalSince(last.end) <= 24 * hour, start.timeIntervalSince(last.start) < 14 * 24 * hour {
                found[found.count - 1] = DateInterval(start: last.start, end: start + hour)
            } else {
                found.append(DateInterval(start: start, duration: hour))
            }
        }
        return found
    }
}

/// Reads Apple Health and sends what is new.
final class Health {
    static let shared = Health()
    /// Whether the user agreed to the details of workouts. Someone who shared workouts before 0.4 has not yet.
    static let courseKey = "workoutCourse"
    let store = HKHealthStore()
    private let defaults = UserDefaults.standard

    func authorize(_ kinds: Set<Kind>) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var types = Set<HKObjectType>(kinds.map(\.type))
        // Distances and heart rate inside a workout need their own permission.
        if kinds.contains(.workout) {
            types.formUnion([HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming),
                             HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate),
                             HKQuantityType(.stepCount), HKQuantityType(.runningPower)] as [HKObjectType])
            if #available(iOS 18, *) {
                types.formUnion([HKQuantityType(.workoutEffortScore), HKQuantityType(.estimatedWorkoutEffortScore)] as [HKObjectType])
            }
        }
        try await store.requestAuthorization(toShare: [], read: types)
    }

    /// Wakes the app in the background when Health has something new. Call once per launch.
    func observe(_ kinds: Set<Kind>, onChange: @escaping () async -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        for kind in kinds {
            store.execute(HKObserverQuery(sampleType: kind.type, predicate: nil) { _, done, error in
                guard error == nil else { return done() }
                Task { await onChange(); done() }
            })
            store.enableBackgroundDelivery(for: kind.type, frequency: kind == .workout || kind == .sleep ? .immediate : .hourly) { _, _ in }
        }
    }

    func sync(_ kind: Kind, with api: API) async throws {
        if kind == .heartRate { try await syncHeartRate(with: api) }
        else if kind == .workout { try await syncWorkouts(with: api) }
        else if kind.isDailyTotal { try await syncTotals(kind, with: api) }
        else { try await syncSamples(kind, with: api) }
    }

    /// Forgets how far a kind was sent, so the next sync starts over.
    func reset(_ kind: Kind) {
        for key in ["anchor", "since", "totals", "deleted", "full"] { defaults.removeObject(forKey: "\(key).\(kind.rawValue)") }
    }

    private func syncSamples(_ kind: Kind, with api: API) async throws {
        try await changes(of: kind, page: 2000) { added, deleted in
            let body = SyncBody(samples: added.compactMap { Sample($0, kind: kind) }, deleted: deleted)
            for part in body.parts(of: 4000) { try await api.call("POST", "sync", part) }
        }
    }

    private func syncWorkouts(with api: API) async throws {
        var sent = Set<UUID>()
        // Small pages: each run takes a few questions to Health.
        try await changes(of: .workout, page: 50) { added, deleted in
            let samples = try await self.withCourse(added)
            try await api.call("POST", "sync", SyncBody(samples: samples, deleted: deleted))
            sent.formUnion(added.map(\.uuid))
        }
        // Again for a few days: the user rates the effort later, and the watch can hand over the rest late.
        let recent = try await recentWorkouts().filter { !sent.contains($0.uuid) }
        if !recent.isEmpty { try await api.call("POST", "sync", SyncBody(samples: try await withCourse(recent))) }
    }

    func recentWorkouts() async throws -> [HKWorkout] {
        try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: Self.daysAgo(3), end: nil))], sortDescriptors: []).result(for: store)
    }

    private func withCourse(_ workouts: [HKSample]) async throws -> [Sample] {
        var samples: [Sample] = []
        for case let workout as HKWorkout in workouts {
            guard var sample = Sample(workout, kind: .workout) else { continue }
            if defaults.bool(forKey: Self.courseKey), workout.startDate >= Self.daysAgo(90) {
                let more = try await WorkoutCourse.read(workout, from: store)
                sample.data?.merge(more) { $1 }
            }
            samples.append(sample)
        }
        return samples
    }

    private func syncHeartRate(with api: API) async throws {
        let deletedKey = "deleted.heart_rate", fullKey = "full.heart_rate"
        let earliest = Self.daysAgo(Kind.heartRate.historyDays)
        try await changes(of: .heartRate, page: .max) { added, deleted in
            var hours = Set(added.map { HeartRate.floor($0.startDate) }).filter { $0 >= earliest }
            // Health does not say when a deleted reading was, so everything is sent again, once a day at most.
            if !deleted.isEmpty { self.defaults.set(true, forKey: deletedKey) }
            let lastFull = self.defaults.object(forKey: fullKey) as? Date ?? .distantPast
            let full = self.defaults.bool(forKey: deletedKey) && lastFull < .now - 86_400
            if full {
                hours = Set(stride(from: HeartRate.floor(earliest), through: .now, by: HeartRate.hour))
            }
            for stretch in HeartRate.stretches(hours) {
                let inside = HKQuery.predicateForSamples(withStart: stretch.start, end: stretch.end, options: .strictStartDate)
                let samples = try await HKSampleQueryDescriptor(
                    predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: inside)],
                    sortDescriptors: [SortDescriptor(\.startDate)]).result(for: self.store)
                let readings = samples.filter { $0.startDate < stretch.end }
                    .map { (at: $0.startDate, bpm: $0.quantity.doubleValue(for: Kind.heartRate.unit)) }
                try await api.call("POST", "sync", SyncBody(heart_rate: HeartRate(from: stretch.start, to: stretch.end, readings: readings)))
            }
            if full {
                self.defaults.set(false, forKey: deletedKey)
                self.defaults.set(Date.now, forKey: fullKey)
            }
        }
    }

    /// Hands over what is new since the last time, page by page.
    private func changes(of kind: Kind, page: Int, send: ([HKSample], [String]) async throws -> Void) async throws {
        let anchorKey = "anchor.\(kind.rawValue)", sinceKey = "since.\(kind.rawValue)"
        let since = defaults.object(forKey: sinceKey) as? Date ?? Self.daysAgo(kind.historyDays)
        defaults.set(since, forKey: sinceKey)
        var anchor = defaults.data(forKey: anchorKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }
        while true {
            let result = try await HKAnchoredObjectQueryDescriptor(
                predicates: [.sample(type: kind.type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil))],
                anchor: anchor, limit: page == .max ? nil : page).result(for: store)
            try await send(result.addedSamples, result.deletedObjects.map(\.uuid.uuidString))
            // Saved only after the server has it, so nothing is lost when a sync is cut short.
            anchor = result.newAnchor
            defaults.set(try? NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true), forKey: anchorKey)
            if page == .max || result.addedSamples.count + result.deletedObjects.count < page { return }
        }
    }

    private func syncTotals(_ kind: Kind, with api: API) async throws {
        let key = "totals.\(kind.rawValue)"
        // A week again each time: the watch can hand over older readings late.
        let from = (defaults.object(forKey: key) as? Date).map { Calendar.current.date(byAdding: .day, value: -7, to: $0)! }
            ?? Self.daysAgo(kind.historyDays)
        let start = Calendar.current.startOfDay(for: from)
        let now = Date()
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: kind.type as! HKQuantityType, predicate: HKQuery.predicateForSamples(withStart: start, end: now)),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        let days = try await query.result(for: store)
        var body = SyncBody()
        days.enumerateStatistics(from: start, to: now) { day, _ in
            guard let sum = day.sumQuantity() else { return }
            body.samples.append(Sample(id: "\(kind.rawValue):\(Self.dayName(day.startDate))", kind: kind, start: day.startDate, end: day.endDate,
                                       value: kind.value(of: sum)))
        }
        if !body.samples.isEmpty { try await api.call("POST", "sync", body) }
        defaults.set(now, forKey: key)
    }

    /// Time asleep since yesterday noon, for the morning report.
    func recentSleep() async throws -> [DateInterval] {
        let noon = Self.daysAgo(1) + 12 * 3600
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: noon, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        return samples.filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) }
    }

    func lastWorkoutEnd() async throws -> Date? {
        try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: Self.daysAgo(1), end: nil))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1).result(for: store).first?.endDate
    }

    static func daysAgo(_ days: Int) -> Date {
        Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -days, to: .now)!)
    }
    static func dayName(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

extension SyncBody {
    /// The server takes a limited number of rows per request.
    func parts(of size: Int) -> [SyncBody] {
        let count = max(samples.count, deleted.count)
        return stride(from: 0, to: count, by: size).map { i in
            SyncBody(samples: Array(samples.dropFirst(i).prefix(size)), deleted: Array(deleted.dropFirst(i).prefix(size)))
        }
    }
}
