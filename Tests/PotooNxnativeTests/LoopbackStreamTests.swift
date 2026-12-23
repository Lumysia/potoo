import Foundation
import PotooInterface
import PotooLoopback
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct LoopbackStreamTests {
    @Test func aStreamNobodyReadsCanStillBeClosed() async throws {
        let (near, far) = try pair()
        defer { _ = Loopback.close(far) }
        let stream = LoopbackStream(fd: near, queue: DispatchQueue(label: "loopback-stream-tests"))
        let sending = Task { try await stream.send(Data(count: 32 << 20)) }
        try await eventually { hasArrivals(far) }
        await stream.close()
        await #expect(throws: Reason.sessionEnded) { try await sending.value }
    }

    @Test func everythingArrivesWhenTheReaderIsSlow() async throws {
        let (near, far) = try pair()
        let queue = DispatchQueue(label: "loopback-stream-tests")
        let sender = LoopbackStream(fd: near, queue: queue)
        let sent = Data((0..<(4 << 20)).map { UInt8(truncatingIfNeeded: $0 / 251) })
        let sending = Task {
            try await sender.send(sent)
            await sender.finish()
        }
        try await eventually { hasArrivals(far) }
        let reader = LoopbackStream(fd: far, queue: queue)
        var received = Data()
        while let chunk = await reader.receive() { received.append(chunk) }
        try await sending.value
        #expect(received == sent)
        await sender.close()
        await reader.close()
    }

    private func hasArrivals(_ fd: Int32) -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, Int32(MSG_PEEK) | Int32(MSG_DONTWAIT)) == 1
    }

    private func pair() throws -> (Int32, Int32) {
        var ends: [Int32] = [0, 0]
        #if canImport(Darwin)
        let made = socketpair(AF_UNIX, SOCK_STREAM, 0, &ends)
        #else
        let made = socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0, &ends)
        #endif
        try #require(made == 0)
        return (ends[0], ends[1])
    }
}
