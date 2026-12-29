import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct HostRunFile: Sendable {
    public static let fileName = "host-run.json"

    public let url: URL

    public init(home: URL) {
        url = home.appending(path: Self.fileName)
    }

    public init(builds: URL) {
        url = builds.appending(path: "in-use.json")
    }

    public func hold(started: Date) -> HostRunHold? {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0, let data = try? JSONEncoder().encode(started) else {
            close(descriptor)
            return nil
        }
        ftruncate(descriptor, 0)
        _ = data.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) }
        return HostRunHold(descriptor: descriptor)
    }

    public var isHeld: Bool {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_SH | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    public func started() -> Date? {
        guard isHeld, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Date.self, from: data)
    }
}

public final class HostRunHold: Sendable {
    private let descriptor: Int32

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
