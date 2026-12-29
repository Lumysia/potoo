import PotooAppModel
import PotooInterface
import SwiftUI

struct GuideBuildHost: View {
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
                GuideStep(number: 1, text: "Open Potoo on your Mac and choose Use the Identity from Another Device.")
                GuideStep(number: 2, text: "Tap Add Your Mac here and scan the code it shows.")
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
                Text("They give you its friend code, and allow you once you’ve asked.")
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
        .onDisappear { if hosts.sources.contains(where: { $0.kind != .asked }) || !hosts.waiting.isEmpty { guide.hostCode = nil } }
    }

    private func addMac() {
        devices = guide.parts.app.devices(on: hosts.burrow)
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

struct GuideMacNeeds: View {
    let model: ThisMacHostModel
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
                    Text("Open Xcode once. Then get the Metal Toolchain in its Settings, under Components.")
                } header: {
                    Text(verbatim: "Xcode")
                } footer: {
                    Text("Xcode is Apple’s and free. Potoo notices by itself when it’s there.")
                }
            }
            ThisMacEngines(model: model)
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
