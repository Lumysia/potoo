import Foundation
import PotooBuildHost
import PotooInterface
import PotooNxnative

/// What an engine's extractor took out of a game's title page: its icons, a JPEG for each
/// language, and its control data.
public struct ControlFolder {
    let url: URL

    public init(_ url: URL) {
        self.url = url
    }

    public func describe(_ source: inout SourceDescription) {
        source.covers = covers
        let control = data
        source.displayVersion = control.flatMap(ControlPlay.displayVersion(in:))
        source.names = control.map { Dictionary(ControlTitles.read($0).map { ($0.tag, $0.title) }, uniquingKeysWith: { first, _ in first }) } ?? [:]
    }

    var data: Data? {
        files.first { $0.lastPathComponent == "control.nacp" }.flatMap { try? Data(contentsOf: $0) }
    }

    var covers: [String: URL]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Dictionary(files.compactMap { file -> (String, URL)? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "jpg", name.hasPrefix("icon_"), let tag = ControlLanguages.tags[String(name.dropFirst("icon_".count))] else { return nil }
            return (tag, file)
        }, uniquingKeysWith: { first, _ in first })
    }

    private var files: [URL] {
        FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
    }
}
