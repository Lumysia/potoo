import PotooAppModel
import PotooInterface
import SwiftUI

struct GuideHostPage: View {
    let page: GuidePage
    let guide: GuideModel

    var body: some View {
        switch page {
        case .buildHost:
            if let hosts = guide.parts.hosts { GuideBuildHost(guide: guide, hosts: hosts) }
        case .firstGame:
            GuideFirstGame(guide: guide, games: guide.parts.games)
        case .macNeeds:
            #if os(macOS)
            if let mac = guide.parts.hosts?.thisMac {
                GuideMacNeeds(model: mac, console: guide.parts.systemFiles).guideContinues(guide)
            }
            #endif
        case .gameFolders:
            #if os(macOS)
            if let mac = guide.parts.hosts?.thisMac {
                SettingsForm { ThisMacFolders(model: mac) }
                    .thisMacFailures(mac)
                    .guideContinues(guide)
            }
            #endif
        default:
            EmptyView()
        }
    }
}

private struct GuideBuildHost: View {
    let guide: GuideModel
    let hosts: BuildHostsModel
    @State private var devices: DevicesModel?

    var body: some View {
        SettingsForm {
            #if os(macOS)
            if let mac = hosts.thisMac { ThisMacService(model: mac) }
            #endif
            if !hosts.sources.isEmpty {
                Section("Build Hosts") {
                    ForEach(hosts.sources) { SourceRow(source: $0) }
                }
            }
            #if os(iOS)
            Section {
                GuideStep(number: 1, text: "Install Potoo on your Mac and choose “Use the Identity from Another Device”.")
                GuideStep(number: 2, text: "Choose “Add Your Mac” below and scan the code the Mac shows.")
                GuideStep(number: 3, text: "On the Mac, start the build host. It appears here by itself.")
                Button("Add Your Mac", action: addMac)
                    .controllerFocus(action: addMac)
            } header: {
                Text("With Your Own Mac")
            }
            #endif
            Section {
                PageLink("Add Build Host") { AddBuildHostView(model: hosts, code: guide.hostCode) }
            } header: {
                Text("With a Friend’s Mac")
            } footer: {
                Text("Ask for its friend code. Your friend then allows you on that Mac.")
            }
        }
        #if os(macOS)
        .thisMacFailures(hosts.thisMac)
        #endif
        .presentsSheet(item: $devices) { model in
            AddDeviceSheet(model: model)
                .sheetSize()
                .onDisappear { Task { await model.cancelAdding() } }
        }
        .guideContinues(guide)
        .onChange(of: hosts.sources.count) { guide.hostCode = nil }
    }

    private func addMac() {
        devices = guide.parts.app.devices(on: hosts.burrow)
    }
}

private struct GuideFirstGame: View {
    let guide: GuideModel
    let games: AddGameModel

    var body: some View {
        SettingsForm {
            #if os(macOS)
            if guide.lacksEngine, let mac = guide.parts.hosts?.thisMac { ThisMacEngines(model: mac, console: guide.parts.systemFiles) }
            #endif
            GameShelves(model: games)
        }
        .failureAlert(Binding(get: { games.failure }, set: { games.failure = $0 }))
        .guideContinues(guide)
    }
}

private struct GuideStep: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill").foregroundStyle(.tint)
        }
    }
}

#if os(macOS)
extension View {
    func thisMacFailures(_ model: ThisMacHostModel?) -> some View {
        failureAlert(Binding(get: { model?.failure }, set: { model?.failure = $0 }))
    }
}

private struct GuideMacNeeds: View {
    let model: ThisMacHostModel
    let console: SystemFilesModel?
    @Environment(\.openURL) private var openURL
    @Environment(\.appearsActive) private var appearsActive
    @State private var hasXcode = true

    private var lacksCompiler: Bool {
        model.engines.contains { $0.engine.problem?.code == Reason.noCompiler.code }
    }

    var body: some View {
        SettingsForm {
            if !hasXcode || lacksCompiler {
                Section {
                    if !hasXcode {
                        Button("Get Xcode", action: getXcode)
                            .controllerFocus(action: getXcode)
                    }
                    Text("Open Xcode once, then get the Metal Toolchain in Xcode › Settings › Components.")
                } header: {
                    Text(verbatim: "Xcode")
                } footer: {
                    Text("Xcode is free. Potoo notices when it’s installed.")
                }
            }
            ThisMacEngines(model: model, console: console)
        }
        .thisMacFailures(model)
        .task(id: appearsActive) {
            hasXcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") != nil
        }
    }

    private func getXcode() {
        if let url = URL(string: "macappstore://apps.apple.com/app/id497799835") { openURL(url) }
    }
}
#endif
