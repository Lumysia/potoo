import PotooAppModel
import PotooInterface
import SwiftUI

struct NotificationsView: View {
    @Bindable var model: NotificationsModel
    var bells: BellWays?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingsForm {
            switch model.permission {
            case .undecided:
                Section {
                    AsyncButton("Allow Notifications") { await model.askPermission() }
                } footer: {
                    Text("Potoo tells you about messages, invitations, friend requests and your games, also while you play.")
                }
            case .denied:
                Section {
                    Button("Turn On in System Settings…") { openSystemSettings() }
                } footer: {
                    Text("Notifications from Potoo are turned off in System Settings.")
                }
            case .allowed:
                EmptyView()
            }
            Section {
                ForEach(NoticeKind.allCases, id: \.self) { kind in
                    Toggle(kind.definition.title.shown, isOn: Binding(get: { !model.off.contains(kind) }, set: { on in Task { await model.set(kind, on: on) } }))
                }
            } footer: {
                Text("A muted chat never sends notifications.")
            }
            if let bells, bells.isOffered {
                Section {
                    PageLink("When Potoo Is Closed") { BellView(bells: bells) }
                }
            }
        }
        .navigationTitle("Notifications")
        .task { await model.follow() }
        .task(id: scenePhase) { await model.reload() }
        .failureAlert($model.failure)
    }

    private func openSystemSettings() {
        #if os(macOS)
        let link = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"
        #else
        let link = UIApplication.openNotificationSettingsURLString
        #endif
        if let url = URL(string: link) { openURL(url) }
    }
}
