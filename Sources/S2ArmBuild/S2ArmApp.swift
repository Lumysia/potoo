import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

struct S2ArmApp: Sendable {
    let url: URL

    var resources: URL { url.appending(path: "Contents/Resources", directoryHint: .isDirectory) }
    var engine: URL { resources.appending(path: "Engine", directoryHint: .isDirectory) }
    var runtime: URL { resources.appending(path: "Runtime", directoryHint: .isDirectory) }
    var reader: URL { engine.appending(path: "Binaries/Reader/nx_unpack") }
    var script: URL { engine.appending(path: "pack/oneclick/oneclick.sh") }
    var host: URL { engine.appending(path: "Binaries/S2ArmGame.app", directoryHint: .isDirectory) }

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
