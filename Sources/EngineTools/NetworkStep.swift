import Foundation
import PotooBuildHost
import PotooInterface
import Synchronization

/// One step of setting up an engine that needs the network. Whatever program does it, a step that
/// puts nothing on the disk for a while is ended, and a step that failed is tried again, so a
/// connection that went silent never holds a host up.
struct NetworkStep: Sendable {
    /// How a step behaves on a bad connection.
    struct Patience: Sendable {
        var silence: Duration = .seconds(120)
        var look: Duration = .seconds(1)
        var pauses: [Duration] = [.seconds(5), .seconds(15), .seconds(45)]
        var now: @Sendable () -> ContinuousClock.Instant = { .now }
    }

    /// What the step has put on the disk, and how much of what it was expected to download that is.
    private struct Progress {
        let start: Int64
        var size: Int64
        var share: Int64 = 0
    }

    private final class Seen: Sendable {
        let progress: Mutex<Progress>

        init(_ size: Int64) { progress = Mutex(Progress(start: size, size: size)) }
    }

    @TaskLocal static var patience = Patience()

    /// The files and folders the step writes to. What is in them after a failure has to be of use
    /// to the next try.
    let writes: [URL]
    /// How much it downloads; nil when nobody knows.
    var expecting: Int64?
    /// Whether it unpacks what it downloads as it goes. How much is on the disk then doesn't say how
    /// much has arrived, so the download counts once the step is done.
    var unpacks = false

    @discardableResult
    func run(_ program: String, _ arguments: [String], environment: ToolEnvironment) async throws(Reason) -> String {
        try await persist { () async throws(Reason) in try await Tool.output(program, arguments, environment: environment) }
    }

    func persist<Value: Sendable>(_ work: @escaping @Sendable () async throws(Reason) -> Value) async throws(Reason) -> Value {
        let patience = Self.patience, seen = Seen(await Self.size(of: writes))
        for pause in patience.pauses {
            do throws(Reason) {
                return try await watched(patience, seen, work)
            } catch {
                if error == .cancelled || Task.isCancelled { throw .cancelled }
                Log("engine-setup").problem("phase=network reason=\(error.logged)")
                guard (try? await Task.sleep(for: pause)) != nil else { throw .cancelled }
            }
        }
        return try await watched(patience, seen, work)
    }

    private func watched<Value: Sendable>(_ patience: Patience, _ seen: Seen, _ work: @escaping @Sendable () async throws(Reason) -> Value) async throws(Reason) -> Value {
        let result = await withTaskGroup(of: Result<Value, Reason>?.self) { group in
            group.addTask {
                do throws(Reason) {
                    return .success(try await work())
                } catch {
                    return .failure(error)
                }
            }
            group.addTask { await follow(patience, seen) ? .failure(.offline.with(["error": "nothing arrived for \(patience.silence.components.seconds) seconds"])) : nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        let value = try (result ?? .failure(.cancelled)).get()
        _ = await tell(seen, isWhole: true)
        return value
    }

    /// Tells what arrives until nothing did for too long; false when it was ended before.
    private func follow(_ patience: Patience, _ seen: Seen) async -> Bool {
        var last = patience.now()
        while patience.now() - last < patience.silence {
            guard (try? await Task.sleep(for: patience.look)) != nil else { return false }
            if await tell(seen) { last = patience.now() }
        }
        return true
    }

    /// Whether anything changed since it was `seen`.
    private func tell(_ seen: Seen, isWhole: Bool = false) async -> Bool {
        let now = await Self.size(of: writes)
        let (hasChanged, news) = seen.progress.withLock { progress -> (Bool, EngineFetch.News?) in
            let told = self.news(now, &progress, isWhole: isWhole), hasChanged = now != progress.size
            progress.size = now
            return (hasChanged, told)
        }
        if let news { await EngineFetch.report?(news) }
        return hasChanged
    }

    /// Also tells that nothing came, since the rate falls then.
    private func news(_ now: Int64, _ seen: inout Progress, isWhole: Bool) -> EngineFetch.News? {
        let more = now - seen.size
        guard let expecting else { return more > 0 ? .arrived(more, moved: more) : nil }
        guard isWhole || !unpacks else { return nil }
        let here = min(max(now - seen.start, 0), expecting), share = isWhole ? expecting : here
        defer { seen.share = share }
        return .arrived(share - seen.share, moved: unpacks ? here : min(max(more, 0), max(share - seen.share, 0)))
    }

    @concurrent private static func size(of places: [URL]) async -> Int64 {
        places.reduce(0) { sum, place in
            let files = FileManager.default.enumerator(at: place, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
            return ([place] + files).reduce(sum) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])).flatMap { $0.isRegularFile == true ? $0.fileSize : nil } ?? 0) }
        }
    }
}
