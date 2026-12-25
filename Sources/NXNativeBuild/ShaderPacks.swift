import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooNxnative

/// The shader libraries of a build, packed by the engine's `shader_pack.py`: compressed shader by
/// shader, or as a small pack on a library an earlier build shipped, which devices already have.
struct ShaderPacks {
    /// What a packed library comes to, of the library it is made from.
    static let packed = 0.24
    /// What the next library comes to as a pack on this one, of this one packed.
    static let next = 0.07

    private static let tool = "dm/tools/shader_pack.py"
    private static let base = ".base"

    let python: String
    let environment: ToolEnvironment

    static func packs(_ checkout: URL) -> Bool {
        FileManager.default.fileExists(atPath: checkout.appending(path: tool).path)
    }

    /// Replaces the library images in `folder` by their packs and gives back what the tool said of
    /// them. An image that can't be packed stays.
    func pack(_ folder: URL, with checkout: URL, earlier: [EarlierBuild], events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(Reason) -> [String] {
        let manager = FileManager.default
        var environment = environment
        environment.variables["SHADER_PACK_PROGRESS"] = "json"
        var offered: Set<[String]> = []
        let bases = earlier.flatMap(Self.library).filter { offered.insert($0).inserted }.flatMap { ["--base"] + $0 }
        let made = folder.appending(path: ".packs", directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: made) }
        do {
            let images = try manager.contentsOfDirectory(atPath: folder.path).filter { "shaders/\($0)".hasPrefix(BuildOutput.nvnShaderLibraries) && $0.hasSuffix(".img") }
            var said: [String] = []
            for image in images {
                let source = folder.appending(path: image)
                let run = try await ScriptRun.run(python: python, arguments: [checkout.appending(path: Self.tool).path, "pack", source.path, made.path] + bases, in: folder, environment: environment, progress: PackProgress(), events: events)
                said += run.tail
                for file in try manager.contentsOfDirectory(atPath: made.path).sorted() where !file.hasPrefix(".") {
                    let target = folder.appending(path: file)
                    if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
                    try manager.moveItem(at: made.appending(path: file), to: target)
                }
            }
            return said
        } catch let failure as EngineFailure {
            throw failure.reason.with(["said": failure.logTail.last ?? ""])
        } catch {
            throw Reason(error)
        }
    }

    /// The packs of a build, each with its base when it needs one.
    static func library(of build: EarlierBuild) -> [[String]] {
        guard let entries = try? NxnativeArtifact(engineData: build.engineData).entries.filter({ $0.path.hasPrefix(BuildOutput.nvnShaderLibraries) }) else { return [] }
        let files = Dictionary(entries.compactMap { entry in build.files[entry.chunk].map { (entry.path, $0.path) } }, uniquingKeysWith: { first, _ in first })
        return entries.filter { $0.path.hasSuffix(".img") }.compactMap { image in
            let base = image.path.dropLast(4) + Self.base
            guard let pack = files[image.path], entries.contains(where: { $0.path == base }) == (files[String(base)] != nil) else { return nil }
            return [pack] + [files[String(base)]].compactMap(\.self)
        }
    }

    /// The library chunks after a library of `artifact` is made again, or packed for the first time.
    static func nextLibrary(after artifact: ArtifactManifest, entries: [NxnativeArtifact.Entry], wasPacked: Bool, isRemade: Bool) -> [NextBuild.Part] {
        let bases = Set(entries.filter { $0.path.hasSuffix(base) }.map(\.chunk))
        return artifact.chunks.filter { $0.role == .shaderLibrary }.flatMap { chunk -> [NextBuild.Part] in
            if bases.contains(chunk.digest) { return [NextBuild.Part(chunk: chunk, isRemade: false)] }
            let share = wasPacked ? (bases.isEmpty ? next : 1) : packed
            let made = Chunk(role: chunk.role, digest: .sha256(of: Data("next \(chunk.digest)".utf8)), size: Int64(Double(chunk.size) * share), variant: chunk.variant)
            let kept = wasPacked && bases.isEmpty ? [NextBuild.Part(chunk: chunk, isRemade: false)] : []
            return kept + [NextBuild.Part(chunk: made, isRemade: isRemade)]
        }
    }
}

/// Reads what the tool prints: progress in the build script's own form, and plain lines to keep.
private struct PackProgress: ScriptProgress {
    let step = "pack shaders"
    private var counts = NXNativeProgress()

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        ProgressEvent.parse(line) == nil ? ([], line) : counts.take(line)
    }
}
