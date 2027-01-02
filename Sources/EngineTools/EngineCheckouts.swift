import Foundation
import PotooBuildHost
import PotooInterface

public actor EngineCheckouts {
    private let repository: EngineRepository
    private let folder: URL
    private let holds: String
    private let source: EngineSource?
    private var making: [String: Task<Result<URL, Reason>, Never>] = [:]

    public init(repository: String, folder: URL, holds: String, environment: ToolEnvironment, source: EngineSource? = nil) {
        self.repository = EngineRepository(folder: URL(filePath: repository, directoryHint: .isDirectory), environment: environment)
        self.folder = folder
        self.holds = holds
        self.source = source
    }

    public func checkout(_ commit: String) async throws(Reason) -> URL {
        guard commit.count >= 7, commit.allSatisfy(\.isHexDigit) else { throw Reason.malformed.with(["commit": commit]) }
        let task = making[commit] ?? Task {
            do throws(Reason) {
                return .success(try await make(commit))
            } catch {
                return .failure(error)
            }
        }
        making[commit] = task
        let made = await task.value
        making[commit] = nil
        return try made.get()
    }

    public nonisolated func existing(_ commit: String) -> URL? {
        guard source?.toolset(at: commit).isReady != false else { return nil }
        let checkout = folder.appending(path: commit)
        return FileManager.default.fileExists(atPath: checkout.appending(path: holds).path) ? checkout : nil
    }

    public func remove(_ commit: String) async throws(Reason) {
        guard let checkout = existing(commit) else { return }
        try await repository.remove(checkout)
    }

    private func make(_ commit: String) async throws(Reason) -> URL {
        if let checkout = existing(commit) { return checkout }
        let checkout = folder.appending(path: commit)
        do throws(Reason) {
            try await source?.prepare(commit, repository)
            if let checkout = existing(commit) { return checkout }
            let version = try await repository.resolve(commit)
            try await repository.complete(version, weighing: source?.files[commit])
            try await repository.checkOut(version, to: checkout)
        } catch {
            throw Reason.engineVersionMissing.with(["commit": commit, "error": error.details["error"] ?? error.description])
        }
        await Log("engine-setup").attempt("remove-leftovers") { try await removeLeftovers() }
        return checkout
    }

    /// What a host that was ended left of versions it was making.
    private func removeLeftovers() async throws(Reason) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let commit = name.hasSuffix(".making") ? String(name.dropLast(7)) : name, place = folder.appending(path: name)
            guard making[commit] == nil, !FileManager.default.fileExists(atPath: place.appending(path: holds).path) || name != commit else { continue }
            try await repository.remove(place)
        }
    }
}
