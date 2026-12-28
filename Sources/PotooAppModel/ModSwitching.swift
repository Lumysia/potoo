import Foundation
import PotooInterface

extension AppServices {
    func useMods(_ wanted: [WorkshopEntryID], for title: TitleID) async throws(Reason) {
        guard var choice = await library.choice(for: title) else { throw Reason.noPlayChoice }
        guard let build = await installer.state(of: title).current?.artifact.gameBuild else { throw Reason.notInstalled }
        let mods = try await workshop.modSet(wanted, for: title, build: build)
        guard mods != choice.mods else { return }
        choice.mods = mods
        choice.chosen = Date()
        try await library.choose(choice)
    }

    func turnOnNew(_ added: [WorkshopEntryID], for title: TitleID) async throws(Reason) {
        guard let choice = await library.choice(for: title),
              let build = await installer.state(of: title).current?.artifact.gameBuild
        else { return }
        let usable = await workshop.items(for: title).filter { $0.onDevice && $0.problem == nil && $0.entry.fits(title, build: build) }
        let on = choice.modEntries
        var fresh: [WorkshopItem] = []
        for id in added.filter(on.contains) + added.filter({ !on.contains($0) }) {
            guard let item = usable.first(where: { $0.id == id }), !fresh.contains(where: { $0.conflicts.contains(id) }) else { continue }
            fresh.append(item)
        }
        let displaced = fresh.reduce(into: Set(added).subtracting(fresh.map(\.id))) { $0.formUnion($1.conflicts) }
        let kept = on.filter { id in usable.contains { $0.id == id } && !displaced.contains(id) }
        try await useMods(kept + fresh.map(\.id).filter { !kept.contains($0) }, for: title)
    }

    func kinds(of entry: WorkshopEntry) -> [WorkshopKind] {
        entry.parts.compactMap { workshopKinds[$0.kind] }
    }

    func changesCode(_ entry: WorkshopEntry) -> Bool {
        let platform = system.device.device.deviceClass.platform
        return kinds(of: entry).contains { $0.effect[platform].goesIntoBuild }
    }

    func asksBeforeGetting(_ entry: WorkshopEntry) -> Bool {
        guard changesCode(entry), let author = entry.author else { return false }
        guard case .ready(let burrow) = burrow else { return true }
        return author != PersonRef(burrow.identity.me)
    }
}

extension PlayChoice {
    var modEntries: [WorkshopEntryID] {
        var seen: Set<WorkshopEntryID> = []
        return mods.map(\.entry).filter { seen.insert($0).inserted }
    }
}
