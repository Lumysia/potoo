import Foundation
import PotooBuildHost
import PotooInterface
import PotooNxnative
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

/// Builds games with nxnative through its documented front-end interface: the NSP script with
/// `--work-dir`, `--platform ios-framework` and `--progress json` (nxnative docs/frontends.md).
public struct NXNativeBuilder: EngineBuilder {
    public static let id: EngineID = "nxnative"

    public var engine: EngineID { Self.id }
    let config: NXNativeConfig
    let checkouts: URL

    public init(config: NXNativeConfig, root: URL) {
        self.config = config
        self.checkouts = root.appending(path: "engines")
    }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        let sdk = manifest.target.platform == .iOS ? "iphoneos" : "macosx"
        return Toolchain([
            "xcode": try await Tool.output("/usr/bin/xcodebuild", ["-version"], path: config.path).split(separator: "\n").joined(separator: " "),
            "metal": String(try await Tool.output("/usr/bin/xcrun", ["metal", "--version"], path: config.path).split(separator: "\n").first ?? ""),
            "sdk": "\(sdk) " + (try await Tool.output("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-build-version"], path: config.path)),
        ])
    }

    public func describe(_ files: [URL]) async throws(Reason) -> [SourceDescription?] {
        let extractor = try await checkout(config.engineCommit).appending(path: "dm/tools/nx_extract_bin/nx_extract")
        let listing = try await Tool.output(extractor.path, [config.keys, "--contents"] + files.map(\.path), path: config.path, success: Self.someUnreadable)
        return Self.descriptions(fromContents: listing, count: files.count)
    }

    /// Reads `nx_extract --contents`: a `package <n>` line per file, then a
    /// `content <type> <title id> <version>` line per content meta in it.
    static func descriptions(fromContents listing: String, count: Int) -> [SourceDescription?] {
        var result = [SourceDescription?](repeating: nil, count: count)
        var current: Int?
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.first == "package", fields.count >= 2, let index = Int(fields[1]), result.indices.contains(index) {
                current = index
            } else if fields.first == "content", fields.count == 4, let index = current, result[index] == nil,
                      let id = UInt64(fields[2], radix: 16), let version = Int64(fields[3]), let kind = Self.kinds[String(fields[1])] {
                result[index] = SourceDescription(title: TitleID(String(format: "%016llX", Self.application(of: id, kind: kind))), kind: kind, version: version)
            }
        }
        return result
    }

    /// nx_extract --contents exits 5 when it lists every file but some hold no game package.
    static let someUnreadable: Set<Int32> = [0, 5]

    static let kinds: [String: SourceDescription.Kind] = ["Application": .base, "Patch": .update, "AddOnContent": .dlc]

    static func application(of id: UInt64, kind: SourceDescription.Kind) -> UInt64 {
        switch kind {
        case .base: id
        case .update: id & ~0xFFF
        case .dlc: (id & ~0xFFF) - 0x1000
        }
    }

    public func plannedSteps(for manifest: BuildManifest) -> [String] {
        []
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let arguments: [String]
        let checkout: URL
        do {
            guard job.manifest.target.platform == .iOS else {
                throw Reason.unsupported.with(["platform": job.manifest.target.platform.rawValue])
            }
            checkout = try await self.checkout(job.manifest.engineCommit)
            arguments = try self.arguments(for: job, gpu: "none")
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: Reason(error))
        }
        let run = try await NSPScript.run(python: config.python, script: checkout.appending(path: "scripts/build_ipa_from_nsp.py"), arguments: arguments, in: checkout, path: config.path, events: events)
        var expires: Date?
        do {
            if let signer = config.signer {
                try await signer.sign(job.outputFolder.appending(path: FrameworkOutput.framework), path: config.path)
                expires = try await signer.expiry(path: config.path)
            }
        } catch {
            throw EngineFailure(step: "sign", logTail: run.tail, reason: Reason(error))
        }
        do {
            let output = FrameworkOutput(folder: job.outputFolder, archives: job.outputFolder.deletingLastPathComponent().appending(path: "archives"))
            return EngineOutput(gameBuild: try MainModule.buildID(ofFramework: job.outputFolder.appending(path: FrameworkOutput.framework)), parts: try output.parts(), signatureExpires: expires)
        } catch {
            throw EngineFailure(step: "collect", logTail: run.tail, reason: Reason(error))
        }
    }

    public func makesPipelines(_ artifact: ArtifactManifest) -> Bool {
        guard let layout = try? NxnativeArtifact(engineData: artifact.engineData) else { return false }
        return layout.entries.contains { $0.path.hasPrefix(FrameworkOutput.nvnShaderLibraries) }
    }

    public func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        let arguments: [String]
        let checkout: URL
        do {
            checkout = try await self.checkout(job.manifest.engineCommit)
            arguments = try self.arguments(for: job, gpu: architecture)
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: Reason(error))
        }
        let run = try await NSPScript.run(python: config.python, script: checkout.appending(path: "scripts/build_ipa_from_nsp.py"), arguments: arguments, in: checkout, path: config.path, events: events)
        do {
            let output = FrameworkOutput(folder: job.outputFolder, archives: job.outputFolder.deletingLastPathComponent().appending(path: "archives"))
            return try output.pipelines(for: architecture)
        } catch {
            throw EngineFailure(step: "pipelines", logTail: run.tail, reason: Reason(error))
        }
    }

    public func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        try NxnativeArtifact(entries: parts.map {
            NxnativeArtifact.Entry(path: $0.part.path, chunk: $0.chunk.digest, form: $0.part.isArchive ? .archive : .file, variant: $0.part.variant)
        }).engineData()
    }

    func arguments(for job: EngineJob, gpu: String) throws(Reason) -> [String] {
        var arguments = [
            job.packageFolder.path,
            "--keys", config.keys,
            "--work-dir", job.workFolder.path,
            "--platform", "ios-framework",
            "--out", job.outputFolder.path,
            "--keep-extracted",
            "--gpu", gpu,
            "--no-show-fps",
            "--progress", "json",
        ]
        if !job.codeMods.isEmpty {
            arguments += ["--exefs-patches", job.codeMods.map(\.path).joined(separator: ":")]
        }
        if let setting = job.manifest.options.keys.sorted().first {
            throw Reason.unsupported.with(["setting": setting.rawValue])
        }
        return arguments
    }

    /// A worktree of the engine repository at `commit`, made once and never changed.
    func checkout(_ commit: String) async throws(Reason) -> URL {
        guard commit.count >= 7, commit.allSatisfy(\.isHexDigit) else { throw Reason.malformed.with(["commit": commit]) }
        let folder = checkouts.appending(path: commit)
        if FileManager.default.fileExists(atPath: folder.appending(path: "scripts").path) { return folder }
        let full = try await Tool.output("/usr/bin/git", ["-C", config.repository, "rev-parse", "--verify", "\(commit)^{commit}"], path: config.path)
        _ = try await Tool.output("/usr/bin/git", ["-C", config.repository, "worktree", "add", "--detach", folder.path, full], path: config.path)
        return folder
    }
}
