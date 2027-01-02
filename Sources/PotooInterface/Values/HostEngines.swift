import Foundation

/// A named version of an engine a build host can build with.
public struct EngineVersion: Codable, Hashable, Sendable, Identifiable {
    /// What people see: the upstream version it is made from, and `+potoo.N` when Potoo changed it.
    public var name: String
    /// The commit it is, spelled the way builds made with it name it.
    public var commit: String

    public init(name: String, commit: String) {
        self.name = name
        self.commit = commit
    }

    public var id: String { commit }
}

/// A kind of device an engine's games run on.
public struct EngineTarget: Codable, Hashable, Sendable {
    public var device: DeviceClass
    public var minimumOS: OSVersion

    public init(device: DeviceClass, minimumOS: OSVersion) {
        self.device = device
        self.minimumOS = minimumOS
    }

    public var build: BuildTarget { BuildTarget(platform: device.platform, minimumOS: minimumOS) }
}

/// An operating system a build host runs on.
public enum HostSystem: String, Codable, Sendable {
    case macOS, linux

    public static var current: HostSystem {
        #if os(macOS)
        .macOS
        #else
        .linux
        #endif
    }
}

/// An engine as it is, whatever versions of it a host has: what it is called, where it builds and
/// which devices its games run on.
public struct EngineTraits: Codable, Hashable, Sendable {
    public enum Delivery: String, Codable, Sendable {
        /// Every game is built into an app of its own.
        case appPerGame
        /// One app runs every game and the host only prepares the game's files.
        case sharedApp
    }

    public var engine: EngineID
    public var name: String
    public var targets: [EngineTarget]
    /// What its games can't do without and not every device has.
    public var needs: [DeviceFeature]
    public var delivery: Delivery
    public var buildsOn: [HostSystem]

    public init(engine: EngineID, name: String, targets: [EngineTarget], needs: [DeviceFeature] = [], delivery: Delivery = .appPerGame, buildsOn: [HostSystem]) {
        self.engine = engine
        self.name = name
        self.targets = targets
        self.needs = needs
        self.delivery = delivery
        self.buildsOn = buildsOn
    }

    /// What a build for `device` is made for; throws why the engine's games don't run on it.
    public func target(for device: DeviceInfo) throws(Reason) -> BuildTarget {
        let lacking = needs.filter { device.lacks?.contains($0) == true }
        guard let target = targets.first(where: { $0.device == device.deviceClass }), !lacking.contains(.jit) else { throw Reason.noEngineForDevice }
        guard target.minimumOS <= device.os else { throw Reason.engineNeedsNewerSystem.with(["version": target.minimumOS.description]) }
        guard lacking.isEmpty else { throw Reason.engineNeedsNewerChip }
        return target.build
    }
}

/// An engine a build host offers, with the versions of it a device may ask for, oldest first.
public struct EngineOffer: Codable, Hashable, Sendable, Identifiable {
    public var traits: EngineTraits
    public var versions: [EngineVersion]
    /// The commit of the version the host builds with when nobody asks for another.
    public var current: String
    /// What the host compiles each version with, by its commit; nil from a host that doesn't say.
    public var compilers: [String: Compiler]?

    public init(traits: EngineTraits, versions: [EngineVersion], current: String, compilers: [String: Compiler]? = nil) {
        self.traits = traits
        self.versions = versions
        self.current = current
        self.compilers = compilers
    }

    public var id: EngineID { traits.engine }

    public func offers(_ commit: String) -> Bool {
        versions.contains { $0.commit == commit }
    }
}

extension Collection where Element == EngineOffer {
    /// What people call the engine and version `build` is.
    public func name(of build: BuildEngine) -> String {
        "\(first { $0.id == build.engine }?.traits.name ?? build.engine.rawValue) \(versionName(of: build))"
    }

    /// The name of the version `build` is, or its short commit when none of these is that version.
    public func versionName(of build: BuildEngine) -> String {
        first { $0.id == build.engine }?.versions.first { $0.commit == build.commit }?.name ?? String(build.commit.prefix(9))
    }
}

/// The engine and the commit of it that one build is made with.
public struct BuildEngine: Codable, Hashable, Sendable {
    public var engine: EngineID
    public var commit: String

    public init(engine: EngineID, commit: String) {
        self.engine = engine
        self.commit = commit
    }
}

extension BuildManifest {
    public var builtWith: BuildEngine { BuildEngine(engine: engine, commit: engineCommit) }
}

extension ArtifactManifest {
    public var builtWith: BuildEngine { BuildEngine(engine: engine, commit: engineCommit) }
}

/// The engine a player chose for a game instead of the one its host builds with.
public struct EnginePick: Codable, Hashable, Sendable {
    public var engine: EngineID
    /// Nil follows the version the host builds with.
    public var commit: String?

    public init(engine: EngineID, commit: String? = nil) {
        self.engine = engine
        self.commit = commit
    }
}

/// What a host's owner chose for one engine.
public enum EngineSwitch: Codable, Hashable, Sendable {
    /// The host offers no games with the engine.
    case off
    /// The newest version the host knows, whenever one is added.
    case newest
    case version(commit: String)
}

/// An engine set up on a build host, as the host tells the app beside it.
public struct HostEngine: Codable, Hashable, Sendable, Identifiable {
    public var traits: EngineTraits
    /// Every version the host knows, oldest first, also those it doesn't have yet.
    public var versions: [EngineVersion]
    /// The commit it builds with now; nil while the engine is off or none of its versions is there.
    public var current: String?
    /// Why the host can't build with the version its owner chose.
    public var problem: Reason?
    /// What it compiles that version with.
    public var compiler: Compiler?
    /// The bytes that have arrived of that version while the host gets it; nil while it doesn't.
    public var arrived: Int64?
    /// How much of it the host has to download in all, without what was there before; nil when its
    /// release doesn't say.
    public var total: Int64?
    /// Bytes arriving per second lately; nil while that isn't known.
    public var bytesPerSecond: Int64?

    public init(traits: EngineTraits, versions: [EngineVersion], current: String?, problem: Reason? = nil, compiler: Compiler? = nil, arrived: Int64? = nil, total: Int64? = nil, bytesPerSecond: Int64? = nil) {
        self.traits = traits
        self.versions = versions
        self.current = current
        self.problem = problem
        self.compiler = compiler
        self.arrived = arrived
        self.total = total
        self.bytesPerSecond = bytesPerSecond
    }

    public var id: EngineID { traits.engine }

    /// How long the rest takes to arrive at the recent rate; nil when nobody can tell.
    public var timeLeft: Duration? {
        guard let arrived, let total, arrived < total else { return nil }
        return TransferProgress(downloaded: arrived, toDownload: total, bytesPerSecond: bytesPerSecond).timeLeft
    }
}

extension HostCatalog {
    public func offers(_ build: BuildEngine) -> Bool {
        engines.contains { $0.id == build.engine && $0.offers(build.commit) }
    }

    /// The engines `device` can have games built with here.
    public func engineChoices(on device: DeviceInfo, with runtimes: EngineRegistry) -> EngineChoices {
        var choices = EngineChoices(device: device.deviceClass)
        for offer in engines {
            do throws(Reason) {
                guard runtimes[offer.id] != nil else { throw Reason.unknownEngine.with(["engine": offer.id.rawValue]) }
                _ = try offer.traits.target(for: device)
                choices.offers.append(offer)
            } catch {
                choices.obstacles[offer.id] = error
            }
        }
        return choices
    }

    /// What the host builds `choice` with for `device`: what the player picked while the host
    /// offers it, or else what the host builds with by itself. Throws why none of its engines can.
    public func engine(for choice: PlayChoice, on device: DeviceInfo, with runtimes: EngineRegistry) throws(Reason) -> BuildEngine {
        guard let version = games.first(where: { $0.title == choice.title })?.versions.first(where: { $0.update == choice.update }) else {
            throw Reason.notFound.with(["title": choice.title.rawValue])
        }
        return try engineChoices(on: device, with: runtimes).engine(for: version, picking: choice.engine)
    }
}

/// The engines of one host as one device can use them.
public struct EngineChoices: Hashable, Sendable {
    public var device: DeviceClass
    /// Those whose games run on the device, in the host's order.
    public var offers: [EngineOffer]
    /// Why the others don't.
    public var obstacles: [EngineID: Reason]

    public init(device: DeviceClass, offers: [EngineOffer] = [], obstacles: [EngineID: Reason] = [:]) {
        self.device = device
        self.offers = offers
        self.obstacles = obstacles
    }

    /// The engines that build `version` of a game for the device.
    public func offers(for version: HostGame.Version) -> [EngineOffer] {
        offers.filter { version.engines[$0.id]?.contains(device) == true }
    }

    public func offers(_ pick: EnginePick, for version: HostGame.Version) -> Bool {
        offers(for: version).contains { offer in offer.id == pick.engine && pick.commit.map(offer.offers) != false }
    }

    public func engine(for version: HostGame.Version, picking pick: EnginePick? = nil) throws(Reason) -> BuildEngine {
        let usable = offers(for: version)
        guard let offer = usable.first(where: { $0.id == pick?.engine }) ?? usable.first else {
            throw obstacles.filter { version.engines[$0.key]?.contains(device) == true }.min { $0.key < $1.key }?.value ?? .noEngineForDevice
        }
        guard let pick, pick.engine == offer.id, let commit = pick.commit, offer.offers(commit) else {
            return BuildEngine(engine: offer.id, commit: offer.current)
        }
        return BuildEngine(engine: offer.id, commit: commit)
    }
}
