import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            HStack(spacing: 14) {
                LiveDot()
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.syncing ? "Syncing" : model.error == nil ? "In sync" : "Not in sync")
                        .font(.title.weight(.light)).accessibilityIdentifier("sync_status")
                    if let last = model.lastSync {
                        Text("Apple Health · \(last, format: .relative(presentation: .named))")
                            .font(.subheadline).foregroundStyle(Color.muted).accessibilityIdentifier("sync_time")
                    }
                }
            }
            .padding(.vertical, 6)
            ErrorText(text: model.error, id: "sync_error")

            Card(title: "Agents") {
                ForEach(model.agents) { agent in
                    NavigationLink { AgentView(agent: agent) } label: {
                        Row(icon: agent.logo == nil ? "sparkles" : nil, image: agent.logo, title: agent.title, detail: agent.activity) { Chevron() }
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("agent_row")
                    Line()
                }
                NavigationLink { ConnectView() } label: { Row(icon: "plus", title: "Connect an agent") { Chevron() } }
                    .buttonStyle(.plain).accessibilityIdentifier("open_connect")
            }

            if !model.upcoming.isEmpty {
                Card(title: "Workouts from agents") {
                    ForEach(model.upcoming) { workout in
                        if workout != model.upcoming.first { Line() }
                        NavigationLink { WorkoutView(workout: workout) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                WorkoutBars(plan: workout.plan, height: 44).padding(.top, 14)
                                Row(title: workout.plan.name, detail: "\(workout.plan.dayText) · \(workout.statusText)") { Chevron() }
                            }
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("workout_row")
                    }
                }
            }
        }
        .refreshable { await model.sync() }
        .toolbar {
            ToolbarItem(placement: .principal) { Image("Logo").resizable().scaledToFit().frame(height: 22).accessibilityLabel("inbeat") }
        }
    }
}

extension API.Agent {
    private var app: AgentApp? { brand.flatMap(AgentApp.init) }
    var logo: String? { app?.logo }
    /// Some agents register with a technical name, such as mistral-mcp-client.
    var title: String { app?.name ?? name }
    var activity: String {
        guard let lastAction, let lastUsedAt else { return canSend ? "Can read and send workouts" : "Can read" }
        return "\(lastAction) · \(Date(timeIntervalSince1970: lastUsedAt / 1000).formatted(.relative(presentation: .named)))"
    }
}

struct AgentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let agent: API.Agent

    var body: some View {
        Page(title: agent.title) {
            Card {
                Row(icon: "heart", title: "Reads your Health data") { EmptyView() }
                if agent.canSend { Line(); Row(icon: "applewatch", title: "Sends workouts to your watch") { EmptyView() } }
            }
            Text(agent.activity).font(.footnote).foregroundStyle(Color.muted).padding(.horizontal, 4).accessibilityIdentifier("agent_activity")
            Button("Remove", role: .destructive) { Task { await model.remove(agent); dismiss() } }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("agent_remove")
        }
    }
}
