import PotooAppModel
import PotooInterface
import SwiftUI

struct PermissionsView: View {
    let model: PermissionsModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        SettingsForm {
            Section {
                ForEach(model.shown) { permission in
                    PermissionRow(permission: permission, model: model)
                }
            }
        }
        .navigationTitle("Permissions")
        .task(id: isFollowed ? ObjectIdentifier(model) : nil) {
            if isFollowed { await model.follow() }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.reload() }
        }
        #endif
    }

    /// A system question makes an iPhone and iPad app inactive for a moment, while on a Mac the
    /// page can be read beside the system's settings.
    private var isFollowed: Bool {
        #if os(macOS)
        scenePhase != .background
        #else
        scenePhase == .active
        #endif
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let model: PermissionsModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        LabeledContent {
            answer
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.title.shown)
                    Text(permission.purpose.shown)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: permission.symbol).foregroundStyle(.tint)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var answer: some View {
        switch model.state(of: permission.id) {
        case .allowed:
            Text("Allowed")
        case .notAsked:
            AsyncButton("Allow") { await model.ask(for: permission.id) }.controllerFocus()
        case .denied:
            VStack(alignment: .trailing, spacing: 4) {
                Text("Not Allowed")
                openSettings
            }
        case .unknown:
            VStack(alignment: .trailing, spacing: 4) {
                Text("Unknown")
                AsyncButton("Check Again") { await model.reload(only: permission.id) }.controllerFocus()
                openSettings
            }
        case .unavailable:
            EmptyView()
        case nil:
            ProgressView()
        }
    }

    private var openSettings: some View {
        Button("Open Settings") { permission.settings.open(with: openURL) }
            .controllerFocus { permission.settings.open(with: openURL) }
    }
}
