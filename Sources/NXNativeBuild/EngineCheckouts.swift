import Foundation
import PotooBuildHost
import PotooInterface

/// The engine at each commit builds ask for: a worktree of the engine repository, made once and
/// never changed. A commit the repository doesn't have yet is fetched first.
actor EngineCheckouts {
    private let repository: String
    private let folder: URL
    private let environment: ToolEnvironment
    private var making: [String: Task<Result<URL, Reason>, Never>] = [:]

    init(repository: String, folder: URL, environment: ToolEnvironment) {
        self.repository = repository
        self.folder = folder
        self.environment = environment
    }

    func checkout(_ commit: String) async throws(Reason) -> URL {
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

    /// The worktree of `commit` when it is already here.
    nonisolated func existing(_ commit: String) -> URL? {
        let checkout = folder.appending(path: commit)
        return FileManager.default.fileExists(atPath: checkout.appending(path: "scripts").path) ? checkout : nil
    }

    private func make(_ commit: String) async throws(Reason) -> URL {
        if let checkout = existing(commit) { return checkout }
        let checkout = folder.appending(path: commit)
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

    private static let givingUpOnASilentServer = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=60"]

    private func find(_ commit: String) async throws(Reason) -> String {
        try await git(["rev-parse", "--verify", "\(commit)^{commit}"])
    }

    private func git(_ arguments: [String]) async throws(Reason) -> String {
        try await Tool.output("/usr/bin/git", ["-C", repository] + arguments, environment: environment)
    }
}
