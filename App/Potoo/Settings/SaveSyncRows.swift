import PotooAppModel
import PotooInterface
import SwiftUI

/// The places a player's saves can sync with, as rows of a form.
struct SaveSyncRows: View {
    @Bindable var model: SaveSyncModel
    @State private var isPicking = false
    @State private var copiesTo: Place?
    @Environment(\.scenePhase) private var scenePhase

    private enum Place { case iCloud, folder, thisDevice }

    var body: some View {
        Section {
            if model.offersICloud || model.choice == .iCloud {
                row(.iCloud, Text(verbatim: "iCloud"), systemImage: "icloud") { choose(.iCloud, at: .iCloud) }
                    .disabled(!model.offersICloud)
            }
            row(.folder, Text("Folder"), detail: folderName, systemImage: "folder") { isPicking = true }
                .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
                    switch result {
                    case .success(let folder): choose(.folder(folder), at: .folder)
                    case .failure(let error): model.failure = Reason(error)
                    }
                }
            row(.thisDevice, Text("This Device Only"), systemImage: "internaldrive") { choose(.thisDevice, at: .thisDevice) }
            if let trouble = model.trouble {
                Label {
                    Text(trouble.message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
        } header: {
            Text("Sync Saves With")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(footers, id: \.key) { Text($0) }
            }
        }
        .disabled(model.isWorking)
        .task(id: scenePhase) { await model.reload() }
        .failureAlert($model.failure)
    }

    private func row(_ place: Place, _ title: Text, detail: String? = nil, systemImage: String, action: @escaping () -> Void) -> some View {
        let isChosen = place == chosen
        return Button(action: action) {
            HStack(spacing: 12) {
                Label {
                    title.foregroundStyle(.primary)
                } icon: {
                    Image(systemName: systemImage)
                }
                Spacer()
                if let detail {
                    Text(verbatim: detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if model.isWorking, copiesTo == place {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Copying your saves…"))
                } else if isChosen {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .controllerFocus(action: action)
    }

    private func choose(_ target: SaveSyncTarget, at place: Place) {
        guard place == .folder || place != chosen else { return }
        copiesTo = place
        Task { await model.choose(target) }
    }

    private var chosen: Place? {
        switch model.choice {
        case .iCloud: .iCloud
        case .folder: .folder
        case .thisDevice: .thisDevice
        case nil: nil
        }
    }

    private var folderName: String? {
        if case .folder(let name) = model.choice { name } else { nil }
    }

    private var footers: [LocalizedStringResource] {
        guard let state = model.state else { return [] }
        var footers: [LocalizedStringResource] = switch state.choice {
        case .iCloud: state.offersICloud ? ["Syncs with your devices that use iCloud here too."] : []
        case .folder: [Self.folderFooter]
        case .thisDevice: ["Saves stay on this device."]
        case nil: ["Until you choose, saves stay on this device.", Self.folderFooter]
        }
        #if os(iOS)
        if chosen == .folder || chosen == nil { footers.append("Some storage apps don’t let other apps open their folders.") }
        #endif
        if !state.offersICloud, state.choice == nil || state.choice == .thisDevice {
            footers.append("This copy of Potoo has no iCloud storage of its own. You can choose a folder in iCloud Drive instead.")
        }
        return footers
    }

    private static let folderFooter: LocalizedStringResource = "Choose the same folder on every device. iCloud Drive or a sync app carries the files between them."
}

extension SaveSyncChoice? {
    /// What the texts about saves call the place this device shares them with.
    var placeName: String {
        if case .folder(let name) = self { String(localized: "“\(name)”") } else { "iCloud" }
    }
}

extension SaveSyncModel {
    var syncedPlaceName: String? {
        switch choice {
        case .iCloud, .folder: choice.placeName
        case .thisDevice, nil: nil
        }
    }

    /// Why nothing syncs, when that isn't what the player chose.
    var whyNothingSyncs: LocalizedStringResource? {
        if let trouble { return trouble.message }
        return isNotSetUp ? "To sync them with your other devices, choose a place for your saves in Settings." : nil
    }
}
