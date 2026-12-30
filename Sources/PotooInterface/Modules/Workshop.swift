import Foundation

public enum GroupTag: IdentifierTag {}
/// A Burrow group, in Burrow's string form.
public typealias GroupRef = Identifier<GroupTag>

/// Who a workshop entry is published to.
public enum Audience: Hashable, Sendable {
    case people([PersonRef])
    case group(GroupRef)
    /// The person's own other devices.
    case ownDevices
}

/// How a kind of workshop content takes effect.
public enum WorkshopEffect: Codable, Hashable, Sendable {
    /// Laid over the game at launch.
    case overlay(OverlayRole)
    /// Goes into the build manifest; changing it means a new build.
    case build
    /// Goes into the build, which prepares it; what comes out is laid over at launch.
    case prepared(OverlayRole)
    /// Used by the named module.
    case module(String)

    public var goesIntoBuild: Bool {
        switch self {
        case .build, .prepared: true
        case .overlay, .module: false
        }
    }

    public var launchRole: OverlayRole? {
        switch self {
        case .overlay(let role), .prepared(let role): role
        case .build, .module: nil
        }
    }
}

/// A kind of workshop content. New kinds are registered; nothing else changes.
public struct WorkshopKind: Registrable {
    public var id: WorkshopKindID
    public var name: LocalizedText
    public var effect: Varying<Platform, WorkshopEffect>
    /// Capabilities a build needs for this kind to work.
    public var needs: Set<Capability>

    public init(id: WorkshopKindID, name: LocalizedText, effect: Varying<Platform, WorkshopEffect>, needs: Set<Capability> = []) {
        self.id = id
        self.name = name
        self.effect = effect
        self.needs = needs
    }

    public var key: WorkshopKindID { id }
}

extension Identifier where Tag == WorkshopKindTag {
    public static let resourceMod: WorkshopKindID = "resource-mod"
    public static let codePatch: WorkshopKindID = "code-patch"
    public static let codePlugin: WorkshopKindID = "code-plugin"
    public static let codeReplacement: WorkshopKindID = "code-replacement"
    public static let cheats: WorkshopKindID = "cheats"
}

extension WorkshopKind {
    /// The kinds the first version knows.
    public static let standard: [WorkshopKind] = [
        WorkshopKind(id: .resourceMod, name: "Game Files", effect: Varying(.overlay(.gameFiles)), needs: [.resourceMods]),
        WorkshopKind(id: .codePatch, name: "Code Patch", effect: Varying(.build), needs: [.codeMods]),
        WorkshopKind(id: .codePlugin, name: "Code Plugin", effect: Varying(.prepared(.codePlugins)), needs: [.codePlugins]),
        WorkshopKind(id: .codeReplacement, name: "Code Replacement", effect: Varying(.build), needs: [.codeReplacement]),
        WorkshopKind(id: .cheats, name: "Cheats", effect: Varying(.overlay(.cheats)), needs: [.cheats]),
    ]
}

public struct WorkshopItem: Hashable, Identifiable, Sendable {
    public var entry: WorkshopEntry
    /// The mod's files are on this device; false for one a friend shared that wasn't fetched yet.
    public var onDevice: Bool
    public var problem: Reason?
    /// The mods of the same game on this device that replace a file this one replaces, so they
    /// can't be on together with it.
    public var conflicts: Set<WorkshopEntryID>

    public init(entry: WorkshopEntry, onDevice: Bool, problem: Reason? = nil, conflicts: Set<WorkshopEntryID> = []) {
        self.entry = entry
        self.onDevice = onDevice
        self.problem = problem
        self.conflicts = conflicts
    }

    public var id: WorkshopEntryID { entry.id }
}

public enum WorkshopChange: Hashable, Sendable {
    case items
    case item(WorkshopEntryID)
    /// The mods folder was changed, by hand or by Potoo, and its files have stopped changing.
    case folder
}

/// A mod found in a folder the player picked.
public struct FoundMod: Hashable, Sendable {
    public var name: String
    public var folder: URL
    /// The game the mod's own folders name, when they name one.
    public var title: TitleID?

    public init(name: String, folder: URL, title: TitleID? = nil) {
        self.name = name
        self.folder = folder
        self.title = title
    }
}

/// What a mod's folder holds, as its engine reads it.
public struct ModContents: Hashable, Sendable {
    public struct Part: Hashable, Sendable {
        public var kind: WorkshopKindID
        /// What the part's effect takes, in order: the folder laid over the game, or each file
        /// that goes into a build.
        public var locations: [URL]
        /// The game files the part replaces, by the game's own paths.
        public var replaces: Set<String>

        public init(kind: WorkshopKindID, locations: [URL], replaces: Set<String> = []) {
            self.kind = kind
            self.locations = locations
            self.replaces = replaces
        }
    }

    public var parts: [Part]
    /// The game builds its files name; empty when they name none.
    public var builds: [GameBuildID]
    /// The game versions the mod says it is made for, as people see them; empty when it names none.
    public var versions: [String]
    public var needs: ModNeeds?

    public init(parts: [Part], builds: [GameBuildID] = [], versions: [String] = [], needs: ModNeeds? = nil) {
        self.parts = parts
        self.builds = builds
        self.versions = versions
        self.needs = needs
    }
}

/// How the mods of a platform's games lie on disk. The workshop keeps mods as folders in this
/// layout and asks here what each one is, so no other module knows a platform's file names.
public protocol ModLayout: Sendable {
    /// The mods inside a folder the player picked, however deep; empty when there are none.
    func mods(in folder: URL) -> [FoundMod]
    func contents(of mod: URL) -> ModContents
    /// What to tell someone who picked something without a mod in it.
    var nothingFound: Reason { get }
}

extension ModLayout {
    public var nothingFound: Reason { .noModFound }
}

/// The mods on this device and the ones friends share: adding, publishing and subscribing
/// within a circle, verifying, and turning chosen entries into an ordered mod set. Also the
/// source of launch overlays.
public protocol Workshop: LaunchOverlays {
    func items(for title: TitleID?) async -> [WorkshopItem]
    /// Where a game's mods lie on this device, a folder the player can open.
    nonisolated func folder(of title: TitleID) -> URL
    /// Adds the mods in a folder or archive the player picked to a game, and returns them.
    func add(from source: URL, to title: TitleID) async throws(Reason) -> [WorkshopEntry]
    /// Deletes a mod from this device.
    func remove(_ entry: WorkshopEntryID) async throws(Reason)
    /// Sends a mod on this device, with its files, to its audience.
    func publish(_ entry: WorkshopEntryID, to audience: Audience) async throws(Reason)
    /// Fetches the files of a mod someone shared, verifies them against what the entry says and
    /// adds the mod to this device.
    func subscribe(_ entry: WorkshopEntryID) async throws(Reason)
    /// Orders entries into a mod set for a game build, refusing two mods that bring one game file
    /// and entries that don't fit the build.
    func modSet(_ entries: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection]
    /// The files of a selected mod, for attaching code mods to a build request.
    func files(of selection: ModSelection) async throws(Reason) -> [URL]
    /// Looks at the mods folder now: waits until files being copied into it lie still, adds the
    /// mods in archives, single patches and nested folders put there by hand, and tells `changes()`.
    func look() async
    func changes() -> AsyncStream<WorkshopChange>
}
