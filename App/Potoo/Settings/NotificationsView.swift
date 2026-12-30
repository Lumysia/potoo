import PotooAppModel
import PotooInterface
import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

struct NotificationsView: View {
    @Bindable var model: NotificationsModel
    var bells: BellWays?
    var ringing: OwnRinging?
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
                ForEach(model.kinds, id: \.self) { kind in
                    Toggle(kind.definition.title.shown, isOn: Binding(get: { !model.off.contains(kind) }, set: { on in Task { await model.set(kind, on: on) } }))
                }
            } footer: {
                Text("A muted chat never sends notifications.")
            }
            if let ringing, ringing.isOffered { OwnRingingSection(ringing: ringing) }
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

private struct OwnRingingSection: View {
    @Bindable var ringing: OwnRinging
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Toggle(OwnRinging.definition.title.shown, isOn: Binding(get: { ringing.isOn }, set: { on in Task { await ringing.set(on) } }))
            #if os(macOS)
            if ringing.needsApproval {
                Button("Allow in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
                    .controllerFocus { SMAppService.openSystemSettingsLoginItems() }
            }
            #endif
        } footer: {
            Text("Rings your devices that are set to My Mac under When Potoo Is Closed, as long as Potoo runs, also after you close its window. Only while this is on, Potoo opens at login, without a window. While this Mac sleeps or its lid is shut, nothing rings.")
        }
        .task(id: scenePhase) { await ringing.reload() }
        .failureAlert($ringing.failure)
    }
}
