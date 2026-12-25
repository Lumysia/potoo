import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooMacNative
import PotooNxnative

extension MacNativeBuilder {
    private struct Classified: Decodable {
        var plan: Plan
    }

    struct Plan: Decodable {
        var game: String?
        var base: String?
        var update: String?
        var update_version: Int64?
        var blocks: [String]
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let checkout: URL, request: URL, plan: Plan, port: PortFacts.Port, facts: PortFacts
        let made = job.outputFolder.appending(path: "made", directoryHint: .isDirectory)
        do throws(Reason) {
            guard job.codeMods.isEmpty else { throw Reason.unsupported.with(["mods": "code"]) }
            if let setting = job.manifest.options.keys.sorted().first { throw Reason.unsupported.with(["setting": setting.rawValue]) }
            try await prepare(job.manifest.engineCommit)
            facts = try await self.facts(at: job.manifest.engineCommit)
            checkout = facts.checkout
            guard let found = try await facts.ports()[job.manifest.title.rawValue] else { throw Reason.unsupported.with(["title": job.manifest.title.rawValue]) }
            port = found
            (plan, request) = try await self.plan(job, in: checkout, output: made)
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: error)
        }
        let run = try await ScriptRun.run(python: config.python, arguments: ["-B", "-m", "tools.builder_jobs", "build", request.path, "--history", job.workFolder.appending(path: "history").path], in: checkout, environment: config.environment, progress: MacNativeProgress(), events: events)
        do throws(Reason) {
            let files = [plan.update, plan.base].compactMap { $0 }
            guard let code = files.first else { throw Reason.notFound.with(["file": "base"]) }
            let isUpdate = (plan.update_version ?? 0) > 0
            let build = try await facts.buildID(of: URL(filePath: code), title: job.manifest.title.rawValue, isUpdate: isUpdate)
            let control = job.outputFolder.appending(path: "control", directoryHint: .isDirectory)
            _ = try await facts.contents(of: [URL(filePath: code)], control: control)
            let output = MadeApp(folder: job.outputFolder, made: made, control: control.appending(path: "0/\(MacNativePort.control)"), dataFolder: port.dataFolder)
            return EngineOutput(gameBuild: GameBuildID(build), parts: try output.parts())
        } catch {
            throw EngineFailure(step: "collect", logTail: run.tail, reason: error)
        }
    }

    private func plan(_ job: EngineJob, in checkout: URL, output: URL) async throws(Reason) -> (Plan, URL) {
        let packages: [URL]
        do {
            packages = try FileManager.default.contentsOfDirectory(at: job.packageFolder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: job.workFolder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        let given = [config.keys] + (config.firmware.map { [$0] } ?? []) + packages.map(\.path)
        let said = try await Tool.output(config.python, ["-B", "-m", "tools.builder_jobs", "classify"] + given + ["--work", job.workFolder.path, "--open-fonts"], in: checkout, environment: config.environment)
        guard let line = said.split(separator: "\n").last, let plan = try? JSONDecoder().decode(Classified.self, from: Data(line.utf8)).plan,
              let whole = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["plan"] else {
            throw Reason.unexpected.with(["tool": "classify"])
        }
        guard plan.blocks.isEmpty else { throw Reason.buildFailed.with(["error": plan.blocks.joined(separator: " ")]) }
        let request = job.workFolder.appending(path: "request.json")
        do {
            try JSONSerialization.data(withJSONObject: ["plan": whole, "output_dir": output.path, "work_root": job.workFolder.path, "platform": "macos"]).write(to: request, options: .atomic)
        } catch {
            throw Reason(error)
        }
        return (plan, request)
    }
}

/// The app the engine made, as the parts a device keeps: its big files each one stored once, and
/// everything else of it in one archive.
struct MadeApp {
    static let bigFile: Int64 = 64 << 20

    let folder: URL
    let made: URL
    let control: URL
    let dataFolder: String

    func parts() throws(Reason) -> [EnginePart] {
        let manager = FileManager.default
        let port = folder.appending(path: MacNativePort.folder, directoryHint: .isDirectory), data = folder.appending(path: "data", directoryHint: .isDirectory)
        do {
            guard let app = try manager.contentsOfDirectory(at: made, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw Reason.notFound.with(["file": "app"]) }
            try manager.createDirectory(at: port, withIntermediateDirectories: true)
            try manager.createDirectory(at: data, withIntermediateDirectories: true)
            try manager.moveItem(at: app, to: port.appending(path: MacNativePort.app))
            try manager.copyItem(at: control, to: port.appending(path: MacNativePort.control))
            let files = try files(in: port), programs = files.map { port.appending(path: $0.path) }.filter { manager.isExecutableFile(atPath: $0.path) }
            try MacNativePort(dataFolder: dataFolder, separatesDeviceSave: try separatesDeviceSave(programs)).write(to: port)
            var parts: [EnginePart] = []
            for (index, path) in files.filter({ $0.size >= Self.bigFile }).map(\.path).enumerated() {
                let file = data.appending(path: "\(index)")
                try manager.moveItem(at: port.appending(path: path), to: file)
                parts.append(EnginePart(role: .gameData, file: file, path: "\(MacNativePort.folder)/\(path)"))
            }
            let archive = folder.appending(path: "\(MacNativePort.folder).tar")
            try FolderArchive.write(port, to: archive)
            return [EnginePart(role: .code, file: archive, path: MacNativePort.folder, isArchive: true)] + parts
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
    }

    private func files(in port: URL) throws -> [(path: String, size: Int64)] {
        try FileManager.default.subpathsOfDirectory(atPath: port.path).sorted().compactMap { path in
            let attributes = try FileManager.default.attributesOfItem(atPath: port.appending(path: path).path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
            return (path, (attributes[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// A port that keeps the device's save apart names its folder in its code.
    private func separatesDeviceSave(_ programs: [URL]) throws -> Bool {
        try programs.contains { try Data(contentsOf: $0, options: .alwaysMapped).range(of: Data("%s/save/device\0".utf8)) != nil }
    }
}
