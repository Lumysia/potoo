import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

/// The versions of an engine that is released as one file, each downloaded once, checked and
/// unpacked into a folder of its own.
public actor ReleasedEngines {
    /// Makes the engine, a file or folder that isn't there yet, from the release that was downloaded.
    public typealias Unpack = @Sendable (_ release: URL, _ engine: URL) async throws(Reason) -> Void

    private let releases: [String: Download]
    private let folder: URL
    private let name: String
    private let environment: ToolEnvironment
    private let unpack: Unpack
    private var making: [String: Task<Result<URL, Reason>, Never>] = [:]

    /// `name` is what the unpacked engine is called in its version's folder.
    public init(_ releases: [String: Download], in folder: URL, named name: String, environment: ToolEnvironment, unpack: @escaping Unpack) {
        self.releases = releases
        self.folder = folder
        self.name = name
        self.environment = environment
        self.unpack = unpack
    }

    public func engine(_ commit: String) async throws(Reason) -> URL {
        if let engine = existing(commit) { return engine }
        guard let release = releases[commit] else { throw Reason.engineVersionMissing.with(["commit": commit]) }
        let task = making[commit] ?? Task {
            do throws(Reason) {
                return .success(try await make(commit, release))
            } catch {
                return .failure(.engineVersionMissing.with(["commit": commit, "error": error.details["error"] ?? error.description]))
            }
        }
        making[commit] = task
        let made = await task.value
        making[commit] = nil
        return try made.get()
    }

    public nonisolated func existing(_ commit: String) -> URL? {
        let engine = place(commit)
        return FileManager.default.fileExists(atPath: engine.path) ? engine : nil
    }

    public func remove(_ commit: String) throws(Reason) {
        try FileCloner.remove(place(commit).deletingLastPathComponent())
    }

    private nonisolated func place(_ commit: String) -> URL {
        folder.appending(path: "\(commit)/\(name)", directoryHint: .isDirectory)
    }

    private func make(_ commit: String, _ release: Download) async throws(Reason) -> URL {
        let manager = FileManager.default
        let place = place(commit), download = folder.appending(path: "\(commit).download"), unpacked = folder.appending(path: "\(commit).unpacked/\(name)", directoryHint: .isDirectory)
        try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        try FileCloner.remove(unpacked.deletingLastPathComponent())
        try manager.createDirectory(at: unpacked.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        await EngineFetch.report?(.begins(release.left(at: download)))
        try await release.fetch(to: download, environment: environment)
        try await unpack(download, unpacked)
        try FileCloner.move(unpacked, to: place)
        try FileCloner.remove(unpacked.deletingLastPathComponent())
        try FileCloner.remove(download)
        return place
    }
}
