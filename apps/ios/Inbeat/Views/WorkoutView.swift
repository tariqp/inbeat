import SwiftUI

struct WorkoutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workout: PlannedWorkout

    var body: some View {
        let plan = workout.plan
        Page(title: plan.name) {
            Text("\(plan.dayText) · \(plan.time) · \(plan.sport.capitalized) · from \(workout.agent)")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.horizontal, 4)
            WorkoutBars(plan: plan, height: 90).padding(16).background(Color.card, in: .rect(cornerRadius: 20))
            Card {
                if let step = plan.warmup { StepRow(label: "Warm-up", step: step); Line() }
                ForEach(Array(plan.blocks.enumerated()), id: \.offset) { index, block in
                    if index > 0 { Line() }
                    ForEach(Array(block.steps.enumerated()), id: \.offset) { i, step in
                        if i > 0 { Line() }
                        StepRow(label: i == 0 && block.repeat > 1 ? "Repeat \(block.repeat) ×" : step.type == "recovery" ? "Recovery" : "Work", step: step)
                    }
                }
                if let step = plan.cooldown { Line(); StepRow(label: "Cool-down", step: step) }
            }
            Card {
                Row(icon: "applewatch", title: workout.statusText, detail: workout.error) { EmptyView() }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("workout_status").accessibilityValue(workout.status)
            }
            Button("Remove") { Task { await model.remove(workout); dismiss() } }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("workout_remove")
        }
    }
}

private struct StepRow: View {
    let label: String
    let step: Plan.Step

    var body: some View {
        HStack(spacing: 12) {
            Capsule().fill(step.color).frame(width: 4, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                Text(step.goalText).font(.body.weight(.semibold))
                if let target = step.targetText { Text(target).font(.footnote).foregroundStyle(Color.muted) }
            }
            Spacer()
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine).accessibilityIdentifier("workout_step")
    }
}

/// The workout at a glance: width is time, height is effort.
struct WorkoutBars: View {
    let plan: Plan
    let height: CGFloat

    var body: some View {
        let steps = plan.allSteps
        let total = steps.reduce(0) { $0 + $1.seconds }
        GeometryReader { box in
            let gap: CGFloat = steps.count > 40 ? 1 : 2
            let width = max(0, box.size.width - gap * CGFloat(steps.count - 1))
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    RoundedRectangle(cornerRadius: 3).fill(step.color)
                        .frame(width: width * step.seconds / total, height: height * (step.type == "work" ? 1 : step.type == "recovery" ? 0.35 : 0.55))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension Plan {
    var allSteps: [Step] {
        [warmup].compactMap { $0 } + blocks.flatMap { block in (0..<block.repeat).flatMap { _ in block.steps } } + [cooldown].compactMap { $0 }
    }
    var dayText: String {
        guard let parts = dateComponents, let day = Calendar.current.date(from: parts) else { return date }
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).day().month())
    }
}

extension Plan.Step {
    var color: Color { type == "work" ? .hard : type == "recovery" ? .easy : .steady }
    /// For drawing only; a distance without a pace counts as 6:00 /km.
    var seconds: Double {
        if let durationSeconds { return durationSeconds }
        let pace = paceSecondsPerKm.map { ($0.fastest + $0.slowest) / 2 } ?? 360
        return distanceMeters.map { $0 / 1000 * pace } ?? 300
    }
    var goalText: String {
        if let meters = distanceMeters {
            return meters < 1000 ? "\(Int(meters)) m" : "\((meters / 1000).formatted(.number.precision(.fractionLength(0...2)))) km"
        }
        if let seconds = durationSeconds {
            let minutes = Int(seconds) / 60, rest = Int(seconds) % 60
            return minutes == 0 ? "\(rest) s" : rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
        }
        return "Until you tap"
    }
    var targetText: String? {
        func pace(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
        if let range = paceSecondsPerKm { return "\(pace(range.fastest))–\(pace(range.slowest)) /km" }
        return heartRateBpm.map { "\(Int($0.min))–\(Int($0.max)) bpm" }
    }
}

extension PlannedWorkout {
    var statusText: String {
        switch status {
        case "on_watch": "On your watch"
        case "failed": "Could not be sent"
        default: "Waiting for your watch"
        }
    }
}
