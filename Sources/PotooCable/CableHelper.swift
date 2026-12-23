import Foundation
import PotooInterface
import Synchronization

enum CableLines {
    /// On a thread of its own, so a quiet pipe never holds a task.
    static func lines(from handle: FileHandle) -> AsyncStream<String> {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        let thread = Thread {
            var pending = Data()
            while true {
                let read = handle.availableData
                guard !read.isEmpty else { break }
                pending.append(read)
                while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                    continuation.yield(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
                    pending.removeSubrange(pending.startIndex...end)
                }
            }
            continuation.finish()
        }
        thread.name = "cable lines"
        thread.start()
        return stream
    }

    static func write(_ line: String, to handle: FileHandle) -> Bool {
        guard !line.contains("\n") else { return false }
        do {
            try handle.write(contentsOf: Data((line + "\n").utf8))
            return true
        } catch {
            return false
        }
    }

    /// A write to a pipe whose reader is gone fails instead of ending the process.
    static func survivePipes() {
        signal(SIGPIPE, SIG_IGN)
    }
}

public final class HostFiles: Sendable {
    private let output: FileHandle
    private let state = Mutex<(open: Bool, waiting: [CheckedContinuation<URL?, Never>])>((true, []))

    public init(input: FileHandle = .standardInput, output: FileHandle = .standardOutput, closed: @escaping @Sendable () -> Void) {
        self.output = output
        CableLines.survivePipes()
        let lines = CableLines.lines(from: input)
        Task { [self] in
            for await line in lines {
                let next = state.withLock { $0.waiting.isEmpty ? nil : $0.waiting.removeFirst() }
                next?.resume(returning: line.isEmpty ? nil : URL(fileURLWithPath: line))
            }
            let left = state.withLock { state in
                defer { state = (false, []) }
                return state.waiting
            }
            for waiting in left { waiting.resume(returning: nil) }
            closed()
        }
    }

    public func stored(_ digest: Digest) async -> URL? {
        await withCheckedContinuation { continuation in
            let asked = state.withLock { state in
                guard state.open, !digest.rawValue.isEmpty, CableLines.write(digest.rawValue, to: output) else { return false }
                state.waiting.append(continuation)
                return true
            }
            if !asked { continuation.resume(returning: nil) }
        }
    }
}

public struct CableSupervisor: Sendable {
    public struct Pace: Sendable {
        let first: Duration
        let longest: Duration
        let steady: Duration

        public init(first: Duration = .seconds(5), longest: Duration = .seconds(600), steady: Duration = .seconds(3600)) {
            self.first = first
            self.longest = longest
            self.steady = steady
        }
    }

    let executable: URL
    let arguments: [String]
    let pace: Pace
    let stored: @Sendable (Digest) async -> URL?
    let log = Log("cable")

    public init(executable: URL, arguments: [String], pace: Pace = Pace(), stored: @escaping @Sendable (Digest) async -> URL?) {
        self.executable = executable
        self.arguments = arguments
        self.pace = pace
        self.stored = stored
    }

    public func run() async {
        CableLines.survivePipes()
        var wait = pace.first
        while !Task.isCancelled {
            let started = ContinuousClock.now
            let ended = await runOnce()
            guard !Task.isCancelled else { return }
            if ContinuousClock.now - started >= pace.steady { wait = pace.first }
            log.problem("phase=helper-ended \(ended) restart-in=\(wait.components.seconds)s")
            try? await Task.sleep(for: wait)
            wait = min(wait * 2, pace.longest)
        }
    }

    func runOnce() async -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let questions = Pipe()
        let answers = Pipe()
        process.standardInput = answers
        process.standardOutput = questions
        let (ended, end) = AsyncStream.makeStream(of: String.self)
        process.terminationHandler = { process in
            end.yield(process.terminationReason == .uncaughtSignal ? "signal=\(process.terminationStatus)" : "status=\(process.terminationStatus)")
            end.finish()
        }
        do {
            try process.run()
        } catch {
            return "launch=failed reason=\(Reason(error).logged)"
        }
        log.note("phase=helper-started pid=\(process.processIdentifier)")
        try? questions.fileHandleForWriting.close()
        try? answers.fileHandleForReading.close()
        let lines = CableLines.lines(from: questions.fileHandleForReading)
        await withTaskCancellationHandler {
            for await line in lines {
                let file = line.isEmpty ? nil : await stored(Digest(rawValue: line))
                _ = CableLines.write(file?.path ?? "", to: answers.fileHandleForWriting)
            }
        } onCancel: {
            process.terminate()
        }
        try? answers.fileHandleForWriting.close()
        var how = "status=unknown"
        for await reason in ended { how = reason }
        return how
    }
}
