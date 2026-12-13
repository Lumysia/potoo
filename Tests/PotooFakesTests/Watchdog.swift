import Dispatch
import Foundation
import Testing

/// Ends the test process when one test runs past `limit`, after naming it. It runs on its own
/// thread, so it fires even when no task can run any more, and the abort makes the Swift runtime
/// print every thread's backtrace. A time limit can't do either: it only cancels, and needs a
/// running executor to notice.
struct Watchdog: TestTrait, SuiteTrait, TestScoping {
    var limit: Duration

    var isRecursive: Bool { true }

    @concurrent func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        guard !test.isSuite, testCase == nil || !test.isParameterized else { return try await function() }
        let finished = DispatchSemaphore(value: 0)
        let name = test.displayName ?? test.name
        let location = test.sourceLocation
        let deadline = DispatchTime.now() + .milliseconds(Int(limit.components.seconds * 1000))
        let watcher = Thread {
            guard finished.wait(timeout: deadline) == .timedOut else { return }
            FileHandle.standardError.write(Data("Watchdog: \"\(name)\" (\(location.fileID):\(location.line)) ran past \(limit); aborting for a backtrace of every thread.\n".utf8))
            abort()
        }
        watcher.start()
        defer { finished.signal() }
        try await function()
    }
}

extension Trait where Self == Watchdog {
    static func watchdog(_ limit: Duration) -> Self {
        Watchdog(limit: limit)
    }
}
