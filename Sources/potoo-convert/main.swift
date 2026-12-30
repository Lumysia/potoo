import Foundation
import PotooConvert
#if canImport(Darwin)
import PotooAssembly
import PotooEnginesOpen
import PotooInterface
import PotooNxnative
import PotooSigning
#endif

let usage = """
usage:
  potoo-convert plan <snapshot folder> [--json <file>]
  potoo-convert prepare [--home <folder>] <old cloud folder>...
  potoo-convert check-saves <snapshot folder>
  potoo-convert write <snapshot folder> --person <id> --old-device <id> [--root <Potoo folder>] [--device-class mac|iPhone|iPad]
  potoo-convert layout
"""

func option(_ name: String, in rest: inout [String]) -> String? {
    guard let flag = rest.firstIndex(of: name) else { return nil }
    guard rest.indices.contains(flag + 1) else { fail(usage) }
    defer { rest.removeSubrange(flag...(flag + 1)) }
    return rest[flag + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "layout":
    print(SnapshotLayout.guide)
case "prepare":
    var rest = Array(arguments.dropFirst())
    var home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    if let flag = rest.firstIndex(of: "--home") {
        guard rest.indices.contains(flag + 1) else { fail(usage) }
        home = URL(fileURLWithPath: rest[flag + 1], isDirectory: true)
        rest.removeSubrange(flag...(flag + 1))
    }
    var ready = true
    let unmounted = MountedVolumes.unmountedSaveFolders(home: home)
    for volume in Set(unmounted.map(\.volume)).sorted() {
        ready = false
        let titles = unmounted.filter { $0.volume == volume }.map(\.title).sorted()
        print("NOT MOUNTED: \(volume) holds the saves of \(titles.joined(separator: ", ")); connect it before copying the old data")
    }
    #if canImport(Darwin)
    let items = rest.flatMap { CloudDownload.notDownloaded(in: URL(fileURLWithPath: $0, isDirectory: true)) }
    print("\(items.count) cloud file(s) not downloaded")
    let failed = await CloudDownload().download(items) { print($0) }
    if !failed.isEmpty { ready = false }
    #else
    if !rest.isEmpty { fail("downloading iCloud files works only on the Mac") }
    #endif
    print(ready ? "ready to copy" : "not ready")
    exit(ready ? 0 : 1)
case "check-saves":
    guard arguments.count == 2 else { fail(usage) }
    do {
        let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let lines = try ConversionWriter(snapshotAt: root, plan: Converter.plan(snapshotAt: root)).checkSaves(scratch: scratch)
        lines.forEach { print($0) }
        if lines.contains(where: { $0.hasPrefix("FAILED") }) { exit(1) }
    } catch {
        fail("\(error)")
    }
case "write":
    var rest = Array(arguments.dropFirst())
    guard let person = option("--person", in: &rest), let oldDevice = option("--old-device", in: &rest) else { fail(usage) }
    let rootPath = option("--root", in: &rest)
    let className = option("--device-class", in: &rest)
    guard rest.count == 1 else { fail(usage) }
    #if canImport(Darwin)
    guard let deviceClass = className.map(DeviceClass.init(rawValue:)) ?? .mac else { fail(usage) }
    do {
        let snapshot = URL(fileURLWithPath: rest[0], isDirectory: true)
        let root = rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Assembly.defaultRoot
        let app = try await Assembly.open(root: root, deviceClass: deviceClass, engines: linkedEngines, hasICloud: AppSignature.running.hasICloud, firstPlayerName: "Player 1")
        guard let engine = app.engines.all.lazy.compactMap({ $0.runtime as? NxnativeRuntime }).first else { fail("this copy has no nxnative") }
        let plan = try Converter.plan(snapshotAt: snapshot)
        let installed = Dictionary(await app.installer.states().compactMap { state in state.current.map { (state.title, $0) } }, uniquingKeysWith: { first, _ in first })
        let builds = installed.mapValues(\.artifact.gameBuild)
        await app.registerSettings()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-write-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let target = ConversionTarget(person: person, oldDevice: oldDevice, newDevices: [oldDevice: app.device.id], slot: app.player.slot)
        let report = try await ConversionWriter(snapshotAt: snapshot, plan: plan).write(target, runtime: engine, saves: app.saves, play: app.sessions, settings: app.settings, engineSetting: { title, name, value in
            guard let build = installed[title] else { return nil }
            return try? await engine.setting(switch: name, value: value, of: build)
        }, gameBuild: { builds[$0] }, scratch: scratch)
        print("device \(app.device.id.rawValue) (\(deviceClass.rawValue)) at \(root.path), player \(app.player.id.rawValue) in slot \(app.player.slot.rawValue)")
        print("console id: \(report.identity ?? "unchanged")")
        for title in report.saves.keys.sorted() { print("save \(title.rawValue): \(report.saves[title]!.digest.rawValue)") }
        for title in report.kept.keys.sorted() { report.kept[title]!.forEach { print("older copy of \(title.rawValue) kept: \($0.rawValue)") } }
        for title in report.consoleUsers.keys.sorted() { print("console user of \(title.rawValue): \(report.consoleUsers[title]!)") }
        print("play records added: \(report.playRecords)")
        report.settings.forEach { print("setting: \($0)") }
        report.skipped.forEach { print("skipped: \($0)") }
    } catch {
        fail("\(error)")
    }
    #else
    fail("writing works only on the Mac")
    #endif
case "plan":
    var rest = Array(arguments.dropFirst())
    var jsonPath: String?
    if let flag = rest.firstIndex(of: "--json") {
        guard rest.indices.contains(flag + 1) else { fail(usage) }
        jsonPath = rest[flag + 1]
        rest.removeSubrange(flag...(flag + 1))
    }
    guard rest.count == 1 else { fail(usage) }
    do {
        let plan = try Converter.plan(snapshotAt: URL(fileURLWithPath: rest[0], isDirectory: true))
        print(PlanSummary.render(plan), terminator: "")
        if let jsonPath {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(plan).write(to: URL(fileURLWithPath: jsonPath))
        }
    } catch {
        fail("\(error)")
    }
default:
    fail(usage)
}
