import Foundation
import PotooBuildHost
import PotooInterface

/// Keeps what a host sends for the export to read afterwards, and prints status like the
/// command line's own transport.
actor ExportTransport: HostTransport {
    private let status = PrintTransport()
    private var messages: [(kind: String, payload: Data)] = []

    func deliver(id: String, kind: String, payload: Data, to person: PersonID) async throws(Reason) {
        messages.append((kind, payload))
    }

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest {
        sha256
    }

    func publish(_ status: HostStatus) async throws(Reason) {
        try await self.status.publish(status)
    }

    func message<Kind: DataKind>(_ kind: Kind.Type, where matches: (Kind) -> Bool) -> Kind? {
        messages.filter { $0.kind == Kind.descriptor.name }.compactMap { try? Wire.decode(Kind.self, from: $0.payload) }.last(where: matches)
    }
}
