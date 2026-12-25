import Foundation

/// A build host as this device sees it.
public struct BuildHost: Hashable, Sendable {
    public enum Origin: Hashable, Sendable {
        /// A person in Burrow who builds for this one, added by friend code or as one of their own devices.
        case person
        /// Finished builds exported into a folder on this device, `name` the folder's own and
        /// `bytes` what it takes; no one builds anything for this device.
        case buildFolder(name: String, bytes: Int64)
    }

    public var id: PersonRef
    public var name: String
    /// The host's latest status; nil while it is offline.
    public var status: HostStatus?
    public var origin: Origin

    public init(id: PersonRef, name: String, status: HostStatus? = nil, origin: Origin = .person) {
        self.id = id
        self.name = name
        self.status = status
        self.origin = origin
    }
}

/// What happens to one build request, in order.
public enum BuildUpdate: Hashable, Sendable {
    case accepted(BuildAccepted)
    case standing(BuildStanding)
    /// The host holds its work back for this reason; nil once it goes on.
    case paused(Reason?)
    case finished(BuildFinished.Result)
}

/// A pipeline archive for a build this device requested, or the host's word that none will come.
public enum PipelineUpdate: Hashable, Sendable {
    case ready(request: BuildRequestID, chunk: Chunk)
    case failed(request: BuildRequestID, reason: Reason)
}

/// What changed on the client's side.
public enum BuildClientChange: Hashable, Sendable {
    /// Which hosts there are, or what one is called.
    case hosts
    /// What a host says of itself now, or that it went offline.
    case status
    case catalog(PersonRef)
}

/// Talks to build hosts. Hosts are people in Burrow, so the real client speaks the build
/// message kinds, reads host status, and fetches chunks as Burrow files; devices never open
/// another protocol to a host.
public protocol BuildServiceClient: Sendable {
    /// The hosts this person may use.
    func hosts() async -> [BuildHost]

    /// A host's latest catalog, nil until one arrived.
    func catalog(of host: PersonRef) async -> HostCatalog?

    /// Sends a request; it waits in Burrow's outbox while either side is offline.
    /// `attachments` are the code mod files the manifest names.
    func submit(_ request: BuildRequest, to host: PersonRef, attachments: [URL]) async throws(Reason)

    /// Withdraws a request.
    func cancel(_ request: BuildRequestID) async throws(Reason)

    /// A new stream of a request's updates. It first replays what is already known (accepted,
    /// where it stands, the result), so a device that reconnects resumes by request id. The stream finishes after `finished`.
    /// `host` is whom the request was submitted to: only that source answers.
    func updates(of request: BuildRequest, from host: PersonRef) -> AsyncStream<BuildUpdate>

    /// Pipeline archives for this device's requests as hosts send them, hours after the build.
    /// A new stream first replays every answer already received, so an app that restarted
    /// meanwhile still sees them, then follows live.
    func pipelineUpdates() -> AsyncStream<PipelineUpdate>

    /// Fetches a chunk of a request's build to `destination`, reusing pieces this device already
    /// has and resuming a partial file there. Progress tells reused bytes apart from downloaded ones.
    func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason)

    /// Lets the request's big chunks come through a relay when no direct path to their sources
    /// exists; until then they wait for one (`TransferProgress.waiting`).
    func allowRelay(for request: BuildRequestID) async

    /// Fetches one of a game's cover images (`HostGame.covers`) from the host that offers it.
    func fetchCover(_ cover: CoverImage, from host: PersonRef, to destination: URL) async throws(Reason)

    /// Whether the file at `file` is intact `chunk` of the request's build; chunk digests are Burrow file ids, which
    /// only Burrow can recompute.
    func verify(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async throws(Reason) -> Bool

    /// Names where a verified chunk lies for good, so later fetches for the same player take what
    /// they share with it from there. Call it whenever a chunk moved; one already named costs nothing.
    func hold(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async

    /// The chunks' files were deleted, so nothing is taken from them any more.
    func letGo(_ chunks: Set<Digest>) async

    /// Tells a host which chunks this device keeps, so it doesn't clean them up.
    func reportHeld(_ chunks: HeldChunks, to host: PersonRef) async throws(Reason)

    /// Deletes a build folder this device holds, so it is a host no more. A host that is a person
    /// is no folder and throws `unknownHost`; it stops building for this one when unfriended.
    func removeBuildFolder(_ host: PersonRef) async throws(Reason)

    func changes() -> AsyncStream<BuildClientChange>
}
