import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MorningReport.onKey) private var reportOn = false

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
                        Row(icon: "sparkles", title: agent.name, detail: agent.activity) { Chevron() }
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

            Card(title: "Settings") {
                NavigationLink { ReportView() } label: {
                    Row(icon: "sunrise", title: "Morning report", detail: reportOn ? "When your sleep is ready" : "Off") { Chevron() }
                }.buttonStyle(.plain).accessibilityIdentifier("open_report")
                Line()
                NavigationLink { ShareView() } label: {
                    Row(icon: "heart", title: "Shared data", detail: "\(model.kinds.count) of \(Kind.allCases.count) kinds") { Chevron() }
                }.buttonStyle(.plain).accessibilityIdentifier("open_share")
                Line()
                NavigationLink { ServerView() } label: {
                    Row(icon: "server.rack", title: "Server", detail: model.usesOwnServer ? model.server.host() : "inbeat cloud") { Chevron() }
                }.buttonStyle(.plain).accessibilityIdentifier("open_server")
                Line()
                NavigationLink { AccountView() } label: { Row(icon: "person", title: "Account") { Chevron() } }
                    .buttonStyle(.plain).accessibilityIdentifier("open_account")
            }
        }
        .refreshable { await model.sync() }
        .toolbar {
            ToolbarItem(placement: .principal) { Image("Logo").resizable().scaledToFit().frame(height: 22).accessibilityLabel("inbeat") }
            ToolbarItem(placement: .topBarTrailing) {
                Link(destination: Server.source) { Image("GitHub").resizable().scaledToFit().frame(width: 22, height: 22) }
                    .accessibilityLabel("inbeat on GitHub").accessibilityIdentifier("open_github")
            }
        }
    }
}

extension API.Agent {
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
        Page(title: agent.name) {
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

struct AccountView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        Page(title: "Account") {
            Button("Sign out") { Task { await model.signOut() } }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("sign_out")
            Button("Delete account and data") { confirm = true }
                .buttonStyle(MainButton(filled: false)).accessibilityIdentifier("delete_account")
            ErrorText(text: error, id: "account_error")
            if !model.usesOwnServer {
                Link("Privacy", destination: Server.privacy)
                    .font(.footnote).foregroundStyle(Color.muted).underline().frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("open_privacy")
            }
        }
        .confirmationDialog("Delete everything on \(model.server.host() ?? "the server")?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete account and data", role: .destructive) {
                Task { do { try await model.deleteAccount() } catch { self.error = error.localizedDescription } }
            }.accessibilityIdentifier("delete_account_confirm")
        } message: { Text("Apple Health keeps your data. Connected agents lose access.") }
    }
}
