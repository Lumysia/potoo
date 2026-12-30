import Observation
import PotooInterface

/// Everything this copy of Potoo asks the system for, with what the person answered.
@Observable
public final class PermissionsModel {
    static let pause: Duration = .seconds(2)

    private let all: [Permission]
    private var states: [PermissionID: PermissionState] = [:]
    private var asking: Set<PermissionID> = []

    public init(_ permissions: [Permission]) {
        var known: Set<PermissionID> = []
        all = permissions.filter { known.insert($0.id).inserted }
    }

    /// What there is to allow here, once it is known what doesn't apply.
    public var shown: [Permission] {
        guard all.allSatisfy({ $0.isTriedOut || states[$0.id] != nil }) else { return [] }
        return all.filter { states[$0.id] != .unavailable }
    }

    /// Nil until it was read.
    public func state(of id: PermissionID) -> PermissionState? { states[id] }

    /// Reads them now, and again while the page is on screen: the system tells nobody when an
    /// answer changes, and on a Mac its settings are open beside Potoo. What has to be tried out is
    /// read once.
    public func follow() async {
        await reload()
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pause)
            await reload { !$0.isTriedOut }
        }
    }

    public func reload(_ matches: (Permission) -> Bool = { _ in true }) async {
        await read(all.filter(matches))
    }

    public func reload(only id: PermissionID) async {
        await read(all.filter { $0.id == id })
    }

    func isAsking(for id: PermissionID) -> Bool { asking.contains(id) }

    public func ask(for id: PermissionID) async {
        guard let permission = all.first(where: { $0.id == id }), asking.insert(id).inserted else { return }
        states[id] = await permission.ask()
        asking.remove(id)
    }

    private func read(_ permissions: [Permission]) async {
        await withTaskGroup(of: (PermissionID, PermissionState).self) { group in
            for permission in permissions where !asking.contains(permission.id) {
                group.addTask { (permission.id, await permission.state()) }
            }
            for await (id, state) in group where !Task.isCancelled && !asking.contains(id) { states[id] = state }
        }
    }
}
