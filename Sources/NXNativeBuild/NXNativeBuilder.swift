import Foundation
import PotooBuildHost
import PotooInterface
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
    public static let languageSetting: SettingID = "nxnative.language"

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
            arguments = try self.arguments(for: job)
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

    public func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        try Wire.encode(BuildLayout(entries: parts.map { BuildLayout.Entry(path: $0.part.path, digest: $0.chunk.digest, unpack: $0.part.isArchive) }))
    }

    func arguments(for job: EngineJob) throws(Reason) -> [String] {
        var arguments = [
            job.packageFolder.path,
            "--keys", config.keys,
            "--work-dir", job.workFolder.path,
            "--platform", "ios-framework",
            "--out", job.outputFolder.path,
            "--keep-extracted",
            "--gpu", "none",
            "--no-show-fps",
            "--progress", "json",
        ]
        if !job.codeMods.isEmpty {
            arguments += ["--exefs-patches", job.codeMods.map(\.path).joined(separator: ":")]
        }
        for (setting, value) in job.manifest.options.sorted(by: { $0.key < $1.key }) {
            switch (setting, value) {
            case (Self.languageSetting, .string(let language)):
                arguments += ["--language", language]
            default:
                throw Reason.unsupported.with(["setting": setting.rawValue])
            }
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
