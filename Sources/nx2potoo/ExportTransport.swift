import Foundation
import PotooBuildHost
import PotooInterface

/// Keeps what a host sends for the export to read afterwards, and prints status like the
/// command line's own transport.
actor ExportTransport: HostTransport {
    private let status = PrintTransport()
    private var messages: [(kind: String, payload: Data)] = []
    private var waiters: [(arrived: () -> Bool, continuation: CheckedContinuation<Void, Never>)] = []

    func deliver(id: String, kind: String, payload: Data, files: [URL], to person: PersonID) async throws(Reason) {
        messages.append((kind, payload))
        let ready = waiters.filter { $0.arrived() }
        waiters.removeAll { $0.arrived() }
        ready.forEach { $0.continuation.resume() }
    }

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest {
        sha256
    }

    nonisolated func recognizes(_ file: Digest) -> Bool { true }

    func publish(_ status: HostStatus) async throws(Reason) {
        try await self.status.publish(status)
    }

    func message<Kind: DataKind>(_ kind: Kind.Type, where matches: (Kind) -> Bool) -> Kind? {
        messages.filter { $0.kind == Kind.descriptor.name }.compactMap { try? Wire.decode(Kind.self, from: $0.payload) }.last(where: matches)
    }

    /// Returns once a message of `kind` matching `matches` was delivered.
    func wait<Kind: DataKind>(for kind: Kind.Type, where matches: @escaping (Kind) -> Bool) async {
        let arrived = { self.message(kind, where: matches) != nil }
        guard !arrived() else { return }
        await withCheckedContinuation { waiters.append((arrived, $0)) }
    }
}
