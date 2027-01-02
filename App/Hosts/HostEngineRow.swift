#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct HostEngineRow: View {
    let engine: ThisMacHostModel.Engine
    let hostIsOn: Bool
    let choose: (EngineSwitch) async -> Void
    let retry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(selection: selection) {
                ForEach(choices, id: \.self) { Text(verbatim: label($0)).tag($0) }
            } label: {
                Text(verbatim: engine.engine.traits.name)
            }
            .controllerPicker(selection, options: choices, title: Text(verbatim: engine.engine.traits.name)) { Text(verbatim: label($0)) }
            .disabled(!canBuild)
            if hostIsOn || !canBuild {
                Group {
                    if let problem = engine.engine.problem {
                        Text(problem.message)
                        if let error = problem.details["error"] {
                            Text(verbatim: error)
                                .monospaced()
                                .textSelection(.enabled)
                            AsyncButton("Try Again") { await retry() }
                                .controllerFocus()
                        }
                    }
                    if let progress {
                        HStack(spacing: 6) {
                            if engine.engine.problem == nil { ProgressView().controlSize(.small) }
                            progress
                        }
                    }
                    if let compiler = engine.engine.compiler {
                        Text("Compiles with Xcode \(compiler.version).")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var canBuild: Bool { engine.engine.traits.buildsOn.contains(.current) }

    private var choices: [EngineSwitch] {
        [.off] + (engine.options.isEmpty ? [.newest] : engine.options.map(\.choice))
    }

    private var selection: Binding<EngineSwitch> {
        Binding { engine.selection } set: { setting in
            Task { await choose(setting) }
        }
    }

    private func label(_ setting: EngineSwitch) -> String {
        if let option = engine.options.first(where: { $0.choice == setting }) { return option.label }
        return setting == .off ? String(localized: "Off", comment: "An engine this build host doesn’t use") : String(localized: "On", comment: "An engine this build host uses, before it knows the engine’s versions")
    }

    private var progress: Text? {
        if canBuild, engine.setting != .off, engine.engine.versions.isEmpty, engine.engine.problem == nil { return Text("Looking up its versions…") }
        guard canBuild, engine.isBehind, let chosen = engine.chosen else { return nil }
        if let arrived = engine.engine.arrived, let total = engine.engine.total, total > 0 {
            let amount = Text("Getting \(chosen.name)… \(arrived.formatted(.byteCount(style: .file, spellsOutZero: false))) of \(total.formatted(.byteCount(style: .file)))")
            return engine.engine.timeLeft.map { Text("\(amount) · \(Text(verbatim: $0.leftLine))") } ?? amount
        }
        if let arrived = engine.engine.arrived, arrived > 0 {
            return Text("Getting \(chosen.name)… \(arrived.formatted(.byteCount(style: .file))) so far.")
        }
        guard let current = engine.current else { return engine.engine.problem == nil ? Text("Getting \(chosen.name)…") : nil }
        return Text("Builds with \(current.name) until \(chosen.name) is here.")
    }
}
#endif
