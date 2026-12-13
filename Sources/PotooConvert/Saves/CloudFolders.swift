import Foundation

struct CloudFileKey: Hashable, Sendable {
    var cloud: String
    var title: String
    var name: String
}

struct CloudFolders: Sendable {
    let snapshot: Snapshot

    func clouds(for device: ManifestDevice) -> [ManifestCloud] {
        snapshot.manifest.cloud.filter { $0.owner == nil || $0.owner == device.owner }
    }

    func titles(in cloud: ManifestCloud) -> [String] {
        Files.names(in: snapshot.cloudFolder(cloud)).filter(TitleIDs.isValid).map(TitleIDs.normalized)
    }

    func titleFolder(_ cloud: ManifestCloud, _ title: String) -> URL? {
        let root = snapshot.cloudFolder(cloud)
        return Files.names(in: root).first { $0.uppercased() == title && Files.isDirectory(root.appendingPathComponent($0)) }.map { root.appendingPathComponent($0) }
    }

    /// Every save file of a title in a cloud folder, downloaded or still an iCloud placeholder.
    func stems(in cloud: ManifestCloud, title: String) -> [String] {
        guard let folder = titleFolder(cloud, title) else { return [] }
        let names = Files.names(in: folder)
        let downloaded = names.filter { $0.hasSuffix(Self.saveExtension) }.map { String($0.dropLast(Self.saveExtension.count)) }
        let placeholders = names.filter { $0.hasPrefix(".") && $0.hasSuffix(Self.saveExtension + Self.placeholderExtension) }
            .map { String($0.dropFirst().dropLast((Self.saveExtension + Self.placeholderExtension).count)) }
        return downloaded + placeholders.filter { !downloaded.contains($0) }
    }

    func file(_ cloud: ManifestCloud, title: String, stem: String) -> CloudSaveFile? {
        guard let folder = titleFolder(cloud, title) else { return nil }
        let url = folder.appendingPathComponent(stem + Self.saveExtension)
        let placeholder = folder.appendingPathComponent(".\(stem)\(Self.saveExtension)\(Self.placeholderExtension)")
        guard Files.exists(url) || Files.exists(placeholder) else { return nil }
        return CloudArchive.inspect(url, relativePath: snapshot.relative(url))
    }

    func sharedID(_ cloud: ManifestCloud, title: String, stem: String) -> SharedConsoleID? {
        guard let folder = titleFolder(cloud, title), let text = Files.text(folder.appendingPathComponent(stem + ".uid")) else { return nil }
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.count == 32, digits.allSatisfy(\.isHexDigit) else { return nil }
        let high = String(digits.prefix(16)), low = String(digits.suffix(16))
        guard UInt64(high, radix: 16) != 0, UInt64(low, radix: 16) != 0 else { return nil }
        return SharedConsoleID(title: title, cloud: cloud.id, stem: stem, high: high.lowercased(), low: low.lowercased())
    }

    func uidStems(in cloud: ManifestCloud, title: String) -> [String] {
        guard let folder = titleFolder(cloud, title) else { return [] }
        return Files.names(in: folder).filter { $0.hasSuffix(".uid") }.map { String($0.dropLast(".uid".count)) }
    }

    static let saveExtension = ".dmsync"
    static let placeholderExtension = ".icloud"

    static func slotStem(_ slot: Int) -> String { slot == 1 ? "save" : "save_user\(slot)" }
}
