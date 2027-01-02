import Foundation
import PotooBuildHost
import PotooInterface

/// The clone an engine's versions are checked out from.
struct EngineRepository: Sendable {
    /// So many files come in one go. Git keeps nothing of a transfer that broke off, and a version
    /// of an engine is over 100 MB.
    private static let batch = 200
    private static let listing = 1 << 26
    /// Git checks this itself, also where it starts a transfer on its own.
    private static let givingUpOnASilentServer = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=60"]

    let folder: URL
    let environment: ToolEnvironment

    /// Makes the clone if there is none and gets a commit without the history before it or its files.
    func take(_ commit: String, from origin: String) async throws(Reason) {
        if !FileManager.default.fileExists(atPath: folder.path) {
            let making = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent).cloning", directoryHint: .isDirectory)
            try FileCloner.remove(making)
            try FileManager.default.createDirectory(at: making, withIntermediateDirectories: true, reason: "engine")
            let new = EngineRepository(folder: making, environment: environment)
            for step in [["init", "--quiet"], ["remote", "add", "origin", origin], ["config", "remote.origin.promisor", "true"], ["config", "remote.origin.partialclonefilter", "blob:none"]] { _ = try await new.git(step) }
            try FileCloner.move(making, to: folder)
        }
        if commit.count == 40, try await find(commit) == nil { try await fetch(["--depth", "1", "--filter=blob:none", "origin", commit]) }
    }

    /// Gets the files of a version that aren't here.
    func complete(_ version: String, weighing weights: EngineRelease.Source? = nil) async throws(Reason) {
        try removeBrokenTransfers()
        let missing = try await missing(of: version)
        for start in stride(from: 0, to: missing.count, by: Self.batch) {
            let names = missing[start..<min(start + Self.batch, missing.count)]
            try await fetch(["--no-auto-maintenance", "--filter=blob:none", "origin"] + names, expecting: weights?.weight(of: names))
        }
    }

    func missing(of version: String) async throws(Reason) -> [String] {
        try await git(["rev-list", "--objects", "--missing=print", "\(version)^{tree}"], limit: Self.listing).split(separator: "\n").filter { $0.hasPrefix("?") }.map { String($0.dropFirst()) }
    }

    /// The whole name of a commit, which is fetched with everything newer if it isn't here.
    func resolve(_ commit: String) async throws(Reason) -> String {
        if let known = try await find(commit) { return known }
        guard (try? await git(["config", "remote.origin.url"])) != nil else { throw Reason.notFound.with(["commit": commit]) }
        try await NetworkStep(writes: [objects]).run("/usr/bin/git", ["-C", folder.path] + Self.givingUpOnASilentServer + ["fetch", "--quiet", "origin"], environment: environment)
        return try await git(["rev-parse", "--verify", "\(commit)^{commit}"])
    }

    /// Everything has to be here already.
    func checkOut(_ version: String, to checkout: URL) async throws(Reason) {
        let making = checkout.deletingLastPathComponent().appending(path: "\(checkout.lastPathComponent).making", directoryHint: .isDirectory)
        for leftover in [making, checkout] { try await remove(leftover) }
        _ = try await git(["worktree", "add", "--force", "--force", "--detach", making.path, version])
        _ = try await git(["worktree", "move", making.path, checkout.path])
    }

    /// Git keeps one it was interrupted in locked, and refuses to make it again.
    func remove(_ checkout: URL) async throws(Reason) {
        _ = try? await git(["worktree", "remove", "--force", "--force", checkout.path])
        try FileCloner.remove(checkout)
        _ = try await git(["worktree", "prune"])
    }

    private var objects: URL { folder.appending(path: ".git/objects", directoryHint: .isDirectory) }

    private func removeBrokenTransfers() throws(Reason) {
        let packs = objects.appending(path: "pack", directoryHint: .isDirectory)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: packs.path)) ?? [] where name.hasPrefix("tmp_") {
            let file = packs.appending(path: name)
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if changed.timeIntervalSinceNow < -3600 { try FileCloner.remove(file) }
        }
    }

    private func fetch(_ wanted: [String], expecting bytes: Int64? = nil) async throws(Reason) {
        let quietly = Self.givingUpOnASilentServer + ["-c", "fetch.negotiationAlgorithm=noop", "fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--recurse-submodules=no"]
        try await NetworkStep(writes: [objects], expecting: bytes).run("/usr/bin/git", ["-C", folder.path] + quietly + wanted, environment: environment)
    }

    private func find(_ commit: String) async throws(Reason) -> String? {
        try? await git(["rev-parse", "--verify", "\(commit)^{commit}"])
    }

    private func git(_ arguments: [String], limit: Int = 1 << 20) async throws(Reason) -> String {
        var alone = environment
        alone.variables["GIT_NO_LAZY_FETCH"] = "1"
        return try await Tool.output("/usr/bin/git", ["-C", folder.path] + Self.givingUpOnASilentServer + arguments, environment: alone, limit: limit)
    }
}
