import ArgumentParser
import Foundation
import PotooCable
import PotooHostBurrow
import PotooInterface

/// The helper `serve` runs for the cable: it writes the chunks devices on this Mac's cable
/// still need, asking its host on standard input and output which file holds each, and ends
/// when the host's end closes.
struct Cable: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cable",
        abstract: "Write chunks onto devices on this Mac's cable for the serve that started it.",
        shouldDisplay: false
    )

    func run() async throws {
        #if os(macOS)
        Log.send(to: StandardErrorLog())
        let host = HostFiles(closed: { Foundation.exit(0) })
        await CablePusher { digest in await host.stored(digest) }.serve(MobileDeviceCables())
        #else
        throw ValidationError("the cable needs macOS")
        #endif
    }
}

/// Log lines on standard error, which `serve` points at its log file.
struct StandardErrorLog: LogSink {
    func write(area: String, line: String, problem: Bool) {
        BuildHostServer.log("\(area)\(problem ? " problem" : "") \(line)")
    }
}
