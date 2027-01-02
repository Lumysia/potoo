import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

public struct FetchedTool: Codable, Hashable, Sendable {
    public var name: String
    public var download: Download
    public var program: String
    public var isInFolder: Bool

    public init(name: String, download: Download, program: String, isInFolder: Bool = false) {
        self.name = name
        self.download = download
        self.program = program
        self.isInFolder = isInFolder
    }

    func program(in tools: URL) -> URL {
        folder(in: tools).appending(path: program)
    }

    func isReady(in tools: URL) -> Bool {
        FileManager.default.fileExists(atPath: program(in: tools).path)
    }

    func left(in tools: URL) -> Int64? { isReady(in: tools) ? 0 : download.left(at: archive(in: tools)) }

    @discardableResult
    public func prepare(in tools: URL, environment: ToolEnvironment) async throws(Reason) -> String {
        let program = program(in: tools).path
        guard !isReady(in: tools) else { return program }
        let archive = archive(in: tools), unpacked = tools.appending(path: "\(name).unpacked", directoryHint: .isDirectory)
        try FileCloner.remove(unpacked)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true, reason: "engine-tools")
        try await download.fetch(to: archive, environment: environment)
        _ = try await Tool.output("/usr/bin/tar", ["-xf", archive.path, "-C", unpacked.path] + (isInFolder ? ["--strip-components", "1"] : []), environment: environment)
        try FileCloner.remove(folder(in: tools))
        try FileCloner.move(unpacked, to: folder(in: tools))
        try FileCloner.remove(archive)
        return program
    }

    private func archive(in tools: URL) -> URL { tools.appending(path: "\(folder(in: tools).lastPathComponent).download") }

    func folder(in tools: URL) -> URL {
        tools.appending(path: "\(name)-\(download.sha256.rawValue.suffix(12))", directoryHint: .isDirectory)
    }
}
