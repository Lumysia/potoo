import Foundation

/// Runs an engine's installed games on this device. Everything engine-specific (environment
/// variables, file layouts, save formats) stays behind this protocol; the app decides what to
/// offer from capabilities alone.
///
/// One runtime per engine, registered in the engine registry at startup. On iOS a session
/// turns the process into the game; on Mac it runs as a child process.
public protocol EngineRuntime: Sendable {
    var engine: EngineID { get }

    /// What `build` can do on `device`.
    func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability>

    /// The game's settings, which the runtime registers when a build is installed or updated.
    /// At launch it turns the resolved values of its own settings into what the engine reads.
    func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition]

    /// The local save of a game's user slot, as the engine stores it; nil when there is none.
    func localSave(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion?

    /// The folder holding a game's user slot save, for snapshots and restores while no session runs.
    func saveFolder(of title: TitleID, slot: UserSlot) async throws(Reason) -> URL

    /// Starts a session. Returns once the session exists; its events tell the rest.
    func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession

    /// Sessions that started but were never settled: the events file and heartbeat left by a
    /// session the system killed, or one that ended while the app wasn't listening.
    func unsettledSessions() async -> [SessionEvidence]

    /// Drops a session's evidence once it is settled, so it is settled only once.
    func forget(_ session: SessionID) async
}

/// The live connection to one running session, valid until it ends. On iOS it is an
/// in-process call; on Mac a local connection to the game process.
public protocol EngineSession: Sendable {
    var id: SessionID { get }

    /// A new stream of the session's events. It first replays the lifecycle events so far
    /// (started, playable, ended), then continues live; packets are never replayed.
    /// The stream finishes after `ended`.
    func events() -> AsyncStream<EngineEvent>

    /// Sends a packet, a seat table, an overlay change or a stop request into the session.
    func send(_ command: EngineCommand) async throws(Reason)
}

/// A registered engine.
public struct EngineDescriptor: Registrable {
    public var id: EngineID
    public var name: String
    public var runtime: any EngineRuntime

    public init(id: EngineID, name: String, runtime: any EngineRuntime) {
        self.id = id
        self.name = name
        self.runtime = runtime
    }

    public var key: EngineID { id }
}

/// The engines this app can run; adding an engine is registering it.
public typealias EngineRegistry = Registry<EngineDescriptor>

extension Registry where Entry == EngineDescriptor {
    /// The runtime for a build, or the reason there is none.
    public func runtime(for build: InstalledBuild) throws(Reason) -> any EngineRuntime {
        guard let descriptor = self[build.engine] else { throw Reason("unknown-engine", ["engine": build.engine.rawValue]) }
        return descriptor.runtime
    }
}
