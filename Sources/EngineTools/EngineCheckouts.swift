import Foundation
import PotooBuildHost
import PotooInterface

public actor EngineCheckouts {
    private let repository: String
    private let folder: URL
    private let holds: String
    private let environment: ToolEnvironment
    private let source: EngineSource?
    private var making: [String: Task<Result<URL, Reason>, Never>] = [:]

    public init(repository: String, folder: URL, holds: String, environment: ToolEnvironment, source: EngineSource? = nil) {
        self.repository = repository
        self.folder = folder
        self.holds = holds
        self.environment = environment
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
        guard source?.python.isReady != false else { return nil }
        let checkout = folder.appending(path: commit)
        return FileManager.default.fileExists(atPath: checkout.appending(path: holds).path) ? checkout : nil
    }

    public func remove(_ commit: String) async throws(Reason) {
        guard let checkout = existing(commit) else { return }
        try FileCloner.remove(checkout)
        _ = try await git(["worktree", "prune"])
    }

    private func make(_ commit: String) async throws(Reason) -> URL {
        if let checkout = existing(commit) { return checkout }
        let checkout = folder.appending(path: commit)
        do throws(Reason) {
            try await source?.prepare(URL(filePath: repository, directoryHint: .isDirectory), environment: environment)
        } catch {
            guard error.code != Reason.engineProgramsMissing.code else { throw error }
            throw Reason.engineVersionMissing.with(["commit": commit, "error": error.details["error"] ?? error.description])
        }
        if let checkout = existing(commit) { return checkout }
        let full = try await revision(commit)
        _ = try await git(["worktree", "add", "--detach", checkout.path, full])
        return checkout
    }

    private func revision(_ commit: String) async throws(Reason) -> String {
        if let known = try? await find(commit) { return known }
        do {
            _ = try await git(Self.givingUpOnASilentServer + ["fetch", "--quiet", "origin"])
            return try await find(commit)
        } catch {
            throw Reason.engineVersionMissing.with(["commit": commit, "error": error.details["error"] ?? error.description])
        }
    }

    static let givingUpOnASilentServer = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=60"]

    private func find(_ commit: String) async throws(Reason) -> String {
        try await git(["rev-parse", "--verify", "\(commit)^{commit}"])
    }

    private func git(_ arguments: [String]) async throws(Reason) -> String {
        try await Tool.output("/usr/bin/git", ["-C", repository] + arguments, environment: environment)
    }
}
