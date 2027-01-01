import Foundation
import PotooTestSupport
import Testing
@testable import NX2PotooCommands

struct HostLogTests {
    @Test func pastItsSizeTheLogStartsOverAndTheNewestLinesAreKept() throws {
        let folder = TemporaryFolder("host-log")
        let log = try #require(HostLog(folder: folder.url, largest: 100))
        let file = folder.url.appending(path: "serve.log")
        let other = try #require(fopen(file.path, "a"))
        defer { fclose(other) }
        func append(_ text: String) {
            fputs(text, other)
            fflush(other)
        }

        append(String(repeating: "a", count: 80))
        log.trim()
        #expect(try Data(contentsOf: file).count == 80)
        append(String(repeating: "b", count: 100))
        log.trim()
        #expect(try Data(contentsOf: file).isEmpty)
        #expect(try String(contentsOf: log.earlier, encoding: .utf8) == String(repeating: "b", count: 100))

        append("next")
        #expect(try String(contentsOf: file, encoding: .utf8) == "next", "whoever holds the file open writes on in it")
    }
}
