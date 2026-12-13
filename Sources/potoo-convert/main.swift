import Foundation
import PotooConvert

let usage = """
usage:
  potoo-convert plan <snapshot folder> [--json <file>]
  potoo-convert prepare [--home <folder>] <old cloud folder>...
  potoo-convert check-saves <snapshot folder>
  potoo-convert layout
"""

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
