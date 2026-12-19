#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

/// Where installed games are kept, and moving them to another folder or drive.
struct GamesLocationSettings: View {
    @Bindable var model: GamesLocationModel
    @State private var choosing = false

    var body: some View {
        SettingsForm {
            Section {
                if let location = model.location {
                    LabeledContent("Location") {
                        Text(verbatim: location.folder.abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(Text(verbatim: location.folder.path))
                    }
                    if location.presence == .disconnected {
                        Label("Connect “\(location.volumeName)” to play the games kept on it.", systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    } else if let available = location.availableBytes {
                        LabeledContent("Available") { Text(available, format: .byteCount(style: .file)) }
                    }
                    HStack {
                        Button("Change…") { choosing = true }
                        if !location.isDefault {
                            Button("Use Default") { Task { await model.choose(nil) } }
                        }
                        Spacer()
                        if FileManager.default.fileExists(atPath: location.folder.path) {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([location.folder]) }
                        }
                    }
                    .disabled(location.presence == .disconnected)
                }
            } header: {
                Text("Games Location")
            } footer: {
                Text("Installed games are kept here and can take tens of gigabytes each. When you choose another folder, Potoo moves your games there.")
            }
        }
        .navigationTitle("Storage")
        .task { await model.follow() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            Task { await model.choose(folder) }
        }
        .alert(
            model.proposed.map(Self.question) ?? Text(verbatim: ""),
            isPresented: Binding(get: { model.proposed != nil }, set: { if !$0 { model.proposed = nil } }),
            presenting: model.proposed
        ) { _ in
            Button("Move Games") { Task { await model.confirm() } }
            Button("Cancel", role: .cancel) {}
        } message: { move in
            Text(Self.explanation(of: move))
        }
        .failureAlert($model.failure)
    }

    private static func question(_ move: GamesMove) -> Text {
        move.volumeName.isEmpty ? Text("Move Games to This Mac?") : Text("Move Games to “\(move.volumeName)”?")
    }

    private static func explanation(of move: GamesMove) -> LocalizedStringResource {
        let path = move.folder.abbreviatedPath
        let size = move.bytes.formatted(.byteCount(style: .file))
        switch (move.copies, move.volumeName.isEmpty) {
        case (true, true): return "Potoo copies \(size) of games to “\(path)”, then removes them from where they are now. Games can’t be played until the move is done."
        case (true, false): return "Potoo copies \(size) of games to “\(path)”, then removes them from where they are now. Games can’t be played until the move is done, and afterwards “\(move.volumeName)” needs to be connected to play them."
        case (false, true): return "Your games move to “\(path)”. It only takes a moment."
        case (false, false): return "Your games move to “\(path)”. It only takes a moment, and afterwards “\(move.volumeName)” needs to be connected to play them."
        }
    }
}
#endif
