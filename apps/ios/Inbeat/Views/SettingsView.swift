import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        Page(title: "Settings") {
            Card {
                NavigationLink { ShareView() } label: {
                    Row(icon: "heart", title: "Shared data", detail: "\(model.kinds.count) of \(Kind.allCases.count) kinds") { Chevron() }
                }.buttonStyle(.plain).accessibilityIdentifier("open_share")
                Line()
                NavigationLink { ServerView() } label: {
                    Row(icon: "server.rack", title: "Server", detail: model.serverName) { Chevron() }
                }.buttonStyle(.plain).accessibilityIdentifier("open_server")
                Line()
                Link(destination: Server.privacy) { Row(icon: "hand.raised", title: "Privacy") { Chevron() } }
                    .accessibilityIdentifier("open_privacy")
            }
            Card(title: "Account") {
                Button { Task { await model.signOut() } } label: { Row(title: "Sign out") { EmptyView() } }
                    .buttonStyle(.plain).accessibilityIdentifier("sign_out")
                Line()
                Button { confirm = true } label: { Row(title: "Delete account and data") { EmptyView() }.foregroundStyle(Color.bad) }
                    .buttonStyle(.plain).accessibilityIdentifier("delete_account")
            }
            ErrorText(text: error, id: "account_error")
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                .font(.footnote).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
                .accessibilityIdentifier("app_version")
            Text("Created by Tarik Pelko")
                .font(.footnote).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
                .accessibilityIdentifier("app_author")
        }
        .confirmationDialog("Delete everything on \(model.serverName)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete account and data", role: .destructive) {
                Task { do { try await model.deleteAccount() } catch { self.error = error.localizedDescription } }
            }.accessibilityIdentifier("delete_account_confirm")
        } message: { Text("Apple Health keeps your data. Connected agents lose access.") }
    }
}
