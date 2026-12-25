#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct HostEngineRow: View {
    let engine: ThisMacHostModel.Engine
    let hostIsOn: Bool
    let choose: (EngineSwitch) async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(selection: selection) {
                ForEach(options, id: \.self) { setting in
                    Text(label(setting)).tag(setting)
                }
            } label: {
                Text(verbatim: engine.engine.traits.name)
            }
            .controllerPicker(selection, options: options, title: Text(verbatim: engine.engine.traits.name)) { Text(label($0)) }
            .disabled(!canBuild)
            if hostIsOn || !canBuild {
                Group {
                    if let problem = engine.engine.problem {
                        Text(problem.message)
                    }
                    if let progress {
                        progress
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var canBuild: Bool { engine.engine.traits.buildsOn.contains(.current) }

    private var options: [EngineSwitch] {
        [.off, .newest] + engine.engine.versions.reversed().map { .version(commit: $0.commit) }
    }

    private var selection: Binding<EngineSwitch> {
        Binding {
            options.contains(engine.setting) ? engine.setting : .newest
        } set: { setting in
            Task { await choose(setting) }
        }
    }

    private func label(_ setting: EngineSwitch) -> String {
        switch setting {
        case .off: String(localized: "Off", comment: "An engine this build host doesn’t use")
        case .newest: engine.engine.versions.last.map { String(localized: "Newest (\($0.name))") } ?? String(localized: "Newest")
        case .version(let commit): engine.engine.versions.first { $0.commit == commit }?.name ?? commit
        }
    }

    private var progress: Text? {
        guard canBuild, engine.isBehind, let chosen = engine.chosen else { return nil }
        guard let current = engine.current else { return engine.engine.problem == nil ? Text("Getting \(chosen.name)…") : nil }
        return Text("Builds with \(current.name) until \(chosen.name) is here.")
    }
}
#endif
