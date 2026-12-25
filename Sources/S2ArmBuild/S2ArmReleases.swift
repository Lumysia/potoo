import Foundation
import PotooBuildHost
import PotooInterface

/// The versions of S2Arm on this machine, each its makers' own app, fetched as they released it.
actor S2ArmReleases {
    typealias Unpack = @Sendable (_ image: URL, _ app: URL) async throws(Reason) -> Void

    private let releases: [String: S2ArmConfig.Release]
    private let folder: URL
    private let unpack: Unpack
    private var making: [String: Task<Result<S2ArmApp, Reason>, Never>] = [:]

    init(releases: [String: S2ArmConfig.Release], folder: URL, unpack: @escaping Unpack) {
        self.releases = releases
        self.folder = folder
        self.unpack = unpack
    }

    func app(_ commit: String) async throws(Reason) -> S2ArmApp {
        if let app = existing(commit) { return app }
        guard let release = releases[commit] else { throw Reason.engineVersionMissing.with(["commit": commit]) }
        let task = making[commit] ?? Task {
            do throws(Reason) {
                return .success(try await make(commit, release))
            } catch {
                return .failure(error)
            }
        }
        making[commit] = task
        let made = await task.value
        making[commit] = nil
        return try made.get()
    }

    nonisolated func existing(_ commit: String) -> S2ArmApp? {
        let app = S2ArmApp(url: place(commit))
        return FileManager.default.fileExists(atPath: app.url.path) ? app : nil
    }

    private nonisolated func place(_ commit: String) -> URL {
        folder.appending(path: "\(commit)/S2Arm.app", directoryHint: .isDirectory)
    }

    private func make(_ commit: String, _ release: S2ArmConfig.Release) async throws(Reason) -> S2ArmApp {
        let manager = FileManager.default
        let place = place(commit), image = folder.appending(path: "\(commit).download"), unpacked = folder.appending(path: "\(commit).unpacked/S2Arm.app", directoryHint: .isDirectory)
        try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        try FileCloner.remove(unpacked.deletingLastPathComponent())
        try manager.createDirectory(at: unpacked.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        _ = try await Tool.output("/usr/bin/curl", ["--fail", "--location", "--silent", "--show-error", "--retry", "3", "--retry-all-errors", "--speed-limit", "1000", "--speed-time", "60", "--output", image.path, release.url], environment: S2ArmConfig.environment)
        guard try Digest.sha256(ofFile: image) == release.sha256 else {
            try FileCloner.remove(image)
            throw Reason.damagedFile.with(["file": "S2Arm", "commit": commit])
        }
        try await unpack(image, unpacked)
        let made = S2ArmApp(url: unpacked)
        guard try made.commit() == commit else { throw Reason.malformed.with(["commit": commit]) }
        try FileCloner.move(unpacked, to: place)
        try FileCloner.remove(unpacked.deletingLastPathComponent())
        try FileCloner.remove(image)
        return S2ArmApp(url: place)
    }

    private struct Attached: Decodable {
        struct Volume: Decodable {
            var mountPoint: String?

            enum CodingKeys: String, CodingKey {
                case mountPoint = "mount-point"
            }
        }

        var volumes: [Volume]

        enum CodingKeys: String, CodingKey {
            case volumes = "system-entities"
        }
    }

    static let unpackingImages: Unpack = { image, app throws(Reason) in
        let said = try await Tool.output("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", image.path], environment: S2ArmConfig.environment)
        guard let volume = (try? PropertyListDecoder().decode(Attached.self, from: Data(said.utf8)))?.volumes.lazy.compactMap(\.mountPoint).first else {
            throw Reason.unexpected.with(["tool": "hdiutil"])
        }
        let copied: Reason?
        do throws(Reason) {
            _ = try await Tool.output("/usr/bin/ditto", ["\(volume)/S2Arm.app", app.path], environment: S2ArmConfig.environment)
            copied = nil
        } catch {
            copied = error
        }
        _ = try? await Tool.output("/usr/bin/hdiutil", ["detach", volume], environment: S2ArmConfig.environment)
        if let copied { throw copied }
    }
}

/// The parts of the engine's app this adapter calls.
struct S2ArmApp: Sendable {
    let url: URL

    private struct Engine: Decodable {
        var commit: String
    }

    var resources: URL { url.appending(path: "Contents/Resources", directoryHint: .isDirectory) }
    var engine: URL { resources.appending(path: "Engine", directoryHint: .isDirectory) }
    var runtime: URL { resources.appending(path: "Runtime", directoryHint: .isDirectory) }
    var reader: URL { engine.appending(path: "Binaries/Reader/nx_unpack") }
    var script: URL { engine.appending(path: "pack/oneclick/oneclick.sh") }
    var host: URL { engine.appending(path: "Binaries/S2ArmGame.app", directoryHint: .isDirectory) }

    func commit() throws(Reason) -> String {
        do {
            return try JSONDecoder().decode(Engine.self, from: Data(contentsOf: engine.appending(path: "engine.json"))).commit
        } catch {
            throw Reason(error)
        }
    }

    /// What its launcher sets, with everything it keeps between runs inside `work`.
    func environment(developer: String?, work: URL) -> ToolEnvironment {
        let python = runtime.appending(path: "python/bin/python3").path, host = host.appending(path: "Contents/MacOS/s2arm-host").path
        let cache = work.appending(path: "cache", directoryHint: .isDirectory), scratch = work.appending(path: "tmp", directoryHint: .isDirectory)
        var variables = [
            "LC_ALL": "C", "TMPDIR": scratch.path,
            "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1", "S2A_PY": python, "S2A_PYTHON": python,
            "S2A_PREBUILT_TOOLS": engine.appending(path: "Binaries/Prepare").path, "S2A_REWRITER_BUNDLED": runtime.appending(path: "bin/s2a-rewrite").path,
            "S2A_NX_UNPACK": reader.path, "S2A_SHELL": resources.appending(path: "Shell").path,
            "S2A_BUNDLED_HOST": host, "DM_GLSLC_HOST": host, "DM_OODLE_HOST": host,
            "S2A_PACK_PURPOSE": "user", "S2A_PACK_PLAT": "macos", "S2A_TARGET": "macos", "S2A_SEED_AOC": "1", "S2A_ROOTS_NO_BOOT": "1",
            "S2A_PSO_REMOTE": "off", "S2A_DL_REMOTE": "off", "S2A_CRASH_QUIET": "1", "S2A_MACHINE_NO_LOCAL": "1", "S2A_CPU_LEDGER": "0",
            "S2A_RUN_ROOT": work.appending(path: "run").path, "S2A_JOB_TMP": scratch.path, "S2A_BEAT_S": "5",
            "DOTNET_CLI_TELEMETRY_OPTOUT": "1", "GIT_CEILING_DIRECTORIES": resources.path,
        ]
        for name in ["DEVELOPER_DIR", "S2A_DEVELOPER_DIR"] { variables[name] = developer }
        for (name, folder) in Self.caches { variables[name] = cache.appending(path: folder).path }
        return ToolEnvironment(path: "\(runtime.path)/python/bin:\(runtime.path)/bin:/usr/bin:/bin:/usr/sbin:/sbin", variables: variables)
    }

    private static let caches = [
        "S2A_DIRECT_CACHE": "direct", "S2A_AOC_CACHE": "aoc", "S2A_CS_CACHE": "nxaot", "S2A_VPX_CACHE": "vpx", "S2A_OPUS_CACHE": "opus",
        "S2A_SHX_CACHE": "shx", "S2A_SHCOLLECT": "shcollect", "S2A_CSCLOSURE_CACHE": "csclosure", "S2A_XCKEY_CACHE": "xckey",
        "S2A_SCHED_DIR": "local-observations", "S2A_USER_SHCACHE": "user-shaders", "GAL_AIR_CACHE": "air", "GAL_PSO_CACHE": "pso",
        "DOTNET_CLI_HOME": "dotnet-home", "NUGET_PACKAGES": "nuget",
    ]
}
