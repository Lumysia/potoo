import Foundation

public enum GroupTag {}
/// A Burrow group, in Burrow's string form.
public typealias GroupID = Identifier<GroupTag>

/// Who a workshop entry is published to.
public enum Audience: Hashable, Sendable {
    case people([PersonID])
    case group(GroupID)
}

/// How a kind of workshop content takes effect.
public enum WorkshopEffect: Codable, Hashable, Sendable {
    /// Laid over the game at launch.
    case overlay(OverlayRole)
    /// Goes into the build manifest; changing it means a new build.
    case build
    /// Used by the named module.
    case module(String)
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
    public static let cheats: WorkshopKindID = "cheats"
}

extension WorkshopKind {
    /// The kinds the first version knows.
    public static let standard: [WorkshopKind] = [
        WorkshopKind(id: .resourceMod, name: LocalizedText(["en": "Game Files", "zh": "游戏文件"]), effect: Varying(.overlay(.gameFiles)), needs: [.resourceMods]),
        WorkshopKind(id: .codePatch, name: LocalizedText(["en": "Code Patch", "zh": "代码补丁"]), effect: Varying(.build), needs: [.codeMods]),
        WorkshopKind(id: .codePlugin, name: LocalizedText(["en": "Code Plugin", "zh": "代码插件"]), effect: Varying(.build, exceptions: [.macOS: .overlay("plugins")]), needs: [.codePlugins]),
        WorkshopKind(id: .cheats, name: LocalizedText(["en": "Cheats", "zh": "金手指"]), effect: Varying(.overlay(.cheats)), needs: [.cheats]),
    ]
}

public struct WorkshopItem: Hashable, Sendable {
    public var entry: WorkshopEntry
    public var subscribed: Bool
    /// The files are here and verified.
    public var ready: Bool
    public var problem: Reason?

    public init(entry: WorkshopEntry, subscribed: Bool, ready: Bool, problem: Reason? = nil) {
        self.entry = entry
        self.subscribed = subscribed
        self.ready = ready
        self.problem = problem
    }
}

public enum WorkshopChange: Hashable, Sendable {
    case items
    case item(WorkshopEntryID)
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

    public init(parts: [Part], builds: [GameBuildID] = []) {
        self.parts = parts
        self.builds = builds
    }
}

/// How an engine's mods lie on disk. The workshop keeps mods as folders in this layout and asks
/// here what each one is, so no other module knows an engine's file names.
public protocol ModLayout: Sendable {
    /// The mods inside a folder the player picked, however deep; empty when there are none.
    func mods(in folder: URL) -> [FoundMod]
    func contents(of mod: URL) -> ModContents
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
    /// Places the files and sends the entry to its audience.
    func publish(_ entry: WorkshopEntry, files: [URL], to audience: Audience) async throws(Reason) -> WorkshopEntry
    func withdraw(_ entry: WorkshopEntryID) async throws(Reason)
    /// Subscribes, then fetches and verifies the files.
    func subscribe(_ entry: WorkshopEntryID) async throws(Reason)
    /// Unsubscribes and deletes files no other mod set uses.
    func unsubscribe(_ entry: WorkshopEntryID) async throws(Reason)
    /// Orders entries into a mod set for a game build, refusing missing or cyclic dependencies,
    /// two mods bringing one game file, and entries that don't fit the build.
    func modSet(_ entries: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection]
    /// The files of a selected mod, for attaching code mods to a build request.
    func files(of selection: ModSelection) async throws(Reason) -> [URL]
    func changes() -> AsyncStream<WorkshopChange>
}
