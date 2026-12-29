import Foundation
import PotooInterface

/// A person's saves in the folder a channel shares: where each is, whose it is, and its history.
public struct SyncedSaves: SaveCloud {
    private let channel: any SaveChannel
    private let person: PersonRef

    public init(over channel: any SaveChannel, of person: PersonRef) {
        self.channel = channel
        self.person = person
    }

    private var files: any ChannelFiles { channel.files }

    public func status() async -> SaveCloudStatus { await channel.status() }

    public func titles() async throws(Reason) -> Set<TitleID> {
        let folders = try await folders()
        return folders.titles(of: try files.files(under: folders.saves))
    }

    public func place(of title: TitleID, people: [UserSlot: PersonRef], device owner: PersonRef?) async throws(Reason) -> SaveCloudPlace {
        let folders = try await folders(), folder = folders.players(of: title)
        try files.create(folder)
        guard let owner else { return SaveCloudPlace(folder: folder, people: people, device: nil) }
        let device = folders.device(of: owner, title)
        try files.create(device)
        return SaveCloudPlace(folder: folder, people: people, device: SaveCloudPlace.Device(owner: owner, folder: device))
    }

    public func download(_ title: TitleID, at place: SaveCloudPlace) async throws(Reason) {
        var found: [URL] = []
        for folder in Set(place.saves.values.flatMap { [$0.folder, $0.game, SaveFolders.history(in: $0.game)] }) { found += try files.files(in: folder) }
        try await files.bringDown(found)
    }

    public func unownedDeviceSave(of title: TitleID) async throws(Reason) -> UnownedCloudSave? {
        let folder = try await players(of: title)
        let history = try await history(in: folder, LineageFile.unownedDeviceEntries).entries
        guard !history.isEmpty else { return nil }
        try await files.bringDown(try files.files(in: folder))
        return UnownedCloudSave(folder: folder, history: history)
    }

    public func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage {
        try await history(in: try await players(of: title)) { LineageFile.entries(in: $0, owner: owner, as: part) }
    }

    public func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves? {
        let folder = try await folders().joint(of: person, title)
        let found = try files.files(under: folder)
        guard !found.isEmpty else { return nil }
        try await files.bringDown(found)
        return JointCloudSaves(folder: folder, history: try await history(in: folder, LineageFile.jointEntries).entries)
    }

    public func append(_ entries: [SaveLineageEntry], of title: TitleID, owner: SaveOwner, by device: DeviceRef) async throws(Reason) {
        guard !entries.isEmpty else { return }
        try await HistoryWriter(files).append(entries, owner: owner, by: device, in: try await players(of: title))
    }

    public func mend(_ title: TitleID, by device: DeviceRef) async throws(Reason) {
        try await HistoryWriter(files).mend(in: try await players(of: title), by: device)
    }

    public func changes() -> AsyncStream<TitleID> {
        let changed = channel.changes()
        let (titles, continuation) = AsyncStream.makeStream(of: TitleID.self, bufferingPolicy: .bufferingNewest(64))
        let following = Task {
            for await files in changed {
                guard let folders = try? await folders() else { continue }
                folders.titles(of: files).forEach { continuation.yield($0) }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in following.cancel() }
        return titles
    }

    private func folders() async throws(Reason) -> SaveFolders {
        SaveFolders(shared: try await channel.folder())
    }

    private func players(of title: TitleID) async throws(Reason) -> URL {
        let folder = try await folders().players(of: title)
        try files.create(folder)
        return folder
    }

    private func history(in folder: URL, _ entries: (Data) -> [SaveLineageEntry]) async throws(Reason) -> SaveLineage {
        let written = try files.files(under: SaveFolders.history(in: folder)).filter { $0.pathExtension == LineageFile.fileExtension }
        try await files.bringDown(written)
        var found = SaveLineage([])
        for file in written {
            let data = try files.read(file)
            found.entries += entries(data)
            if !LineageFile.isWhole(data), !LineageFile.isCopy(file, among: written) { found.damaged.insert(DeviceRef(file.deletingPathExtension().lastPathComponent)) }
        }
        return found
    }
}
