import Foundation
import PotooInterface
import Synchronization

/// The places this copy of the app can sync a person's saves with.
public struct SavePlaces: Sendable {
    /// Nil when this copy of the app has no iCloud storage.
    public var iCloud: (any SaveCloud)?
    /// Nil where the system has no folders to pick.
    public var folders: (any PickedSaveFolders)?

    public init(iCloud: (any SaveCloud)?, folders: (any PickedSaveFolders)? = nil) {
        self.iCloud = iCloud
        self.folders = folders
    }

    func open(_ place: ChosenPlace?, renewed: @escaping @Sendable (KeptFolder) async -> Void) -> (any SaveCloud)? {
        switch place {
        case nil, .iCloud: iCloud
        case .folder(let folder): folders?.open(folder, renewed: renewed)
        case .thisDevice: nil
        }
    }
}

/// Syncs saves with folders the player picks.
public protocol PickedSaveFolders: Sendable {
    /// Makes the place for saves in a folder the player just picked, and returns what finds it again. Throws when saves can't be kept there.
    func keep(_ picked: URL) async throws(Reason) -> KeptFolder
    /// `renewed` gets what finds the folder from now on, when that changes.
    func open(_ folder: KeptFolder, renewed: @escaping @Sendable (KeptFolder) async -> Void) -> any SaveCloud
}

public struct KeptFolder: Codable, Hashable, Sendable {
    public var id = UUID()
    /// What the player knows it by.
    public var name: String
    /// What the system finds it with.
    public var bookmark: Data
    /// The folder in it that holds the saves; nil when it is that folder itself.
    public var inner: String?

    public init(name: String, bookmark: Data, inner: String?) {
        self.name = name
        self.bookmark = bookmark
        self.inner = inner
    }
}

enum ChosenPlace: Codable, Hashable {
    case iCloud
    case folder(KeptFolder)
    case thisDevice
}

/// The one place saves sync with now, and what changes in it, also after the player chose another.
final class CurrentPlace: Sendable {
    private struct State {
        var place: ChosenPlace?
        var cloud: (any SaveCloud)?
        var isFollowed = false
        var following: Task<Void, Never>?
    }

    private let state: Mutex<State>
    private let hub: EventHub<SaveChange>

    init(_ place: ChosenPlace?, _ cloud: (any SaveCloud)?, telling hub: EventHub<SaveChange>) {
        state = Mutex(State(place: place, cloud: cloud))
        self.hub = hub
    }

    deinit {
        state.withLock { $0.following?.cancel() }
    }

    var place: ChosenPlace? { state.withLock { $0.place } }
    var cloud: (any SaveCloud)? { state.withLock { $0.cloud } }
    var isICloud: Bool { state.withLock { $0.cloud != nil && ($0.place ?? .iCloud) == .iCloud } }

    func set(_ place: ChosenPlace, _ cloud: (any SaveCloud)?) {
        state.withLock { state in
            state.place = place
            state.cloud = cloud
            if state.isFollowed { follow(&state) }
        }
    }

    func follow() {
        state.withLock { state in
            guard !state.isFollowed else { return }
            state.isFollowed = true
            follow(&state)
        }
    }

    private func follow(_ state: inout State) {
        state.following?.cancel()
        let changes = state.cloud?.changes()
        state.following = changes.map { changes in Task { [hub] in for await title in changes { hub.send(.changed(title)) } } }
    }
}
