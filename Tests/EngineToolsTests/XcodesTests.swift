import EngineTools
import Foundation
import PotooInterface
import Synchronization
import Testing

struct XcodesTests {
    private func xcode(_ version: String) -> Xcode {
        Xcode(developer: "/\(version)", compiler: Compiler(version: version, build: "B\(version)", metal: "metal \(version)"))
    }

    private func pick(from installed: [String], fits: Set<String>, tested: Set<String> = [], needs: String? = nil) async throws(Reason) -> String {
        let found = installed.map(xcode)
        return try await Xcodes(find: { found }).pick(for: "abc1234") { xcode in
            XcodeVerdict(fits: fits.contains(xcode.compiler.version), isTested: tested.contains(xcode.compiler.version), needs: needs)
        }.compiler.version
    }

    @Test func theNewestTestedOneComesBeforeANewerOneTheEngineOnlyTakes() async throws {
        #expect(try await pick(from: ["27.2", "27.10", "27.3"], fits: ["27.2", "27.10", "27.3"], tested: ["27.2", "27.3"]) == "27.3")
        #expect(try await pick(from: ["27.2", "27.10", "27.3"], fits: ["27.2", "27.10", "27.3"]) == "27.10")
        #expect(try await pick(from: ["27.2", "28.0"], fits: ["27.2"]) == "27.2")
    }

    @Test func withoutOneThatFitsItSaysWhichOneToGet() async {
        await #expect(throws: Reason.noCompiler.with(["version": "27.2"])) { try await pick(from: ["26.0"], fits: [], needs: "27.2") }
        await #expect(throws: Reason.noCompiler) { try await pick(from: [], fits: []) }
    }

    @Test func anEngineVersionIsAskedAboutAnXcodeOnce() async throws {
        let asked = Mutex(0)
        let found = [xcode("27.2")]
        let xcodes = Xcodes(find: { found })
        for commit in ["one", "one", "two"] {
            _ = try await xcodes.pick(for: commit) { _ in
                asked.withLock { $0 += 1 }
                return XcodeVerdict(fits: true)
            }
        }
        #expect(asked.withLock { $0 } == 2)
    }

    @Test func compilersAreOrderedByVersionThenBuildThenMetal() {
        let old = Compiler(version: "27.9", build: "27B52", metal: "metalfe-32023.922.4")
        #expect(old < Compiler(version: "27.10", build: "27A1", metal: "metalfe-1"))
        #expect(old < Compiler(version: "27.9", build: "27B100", metal: "metalfe-1"))
        #expect(old < Compiler(version: "27.9", build: "27B52", metal: "metalfe-32023.922.10"))
        #expect(!(old < old))
    }
}
