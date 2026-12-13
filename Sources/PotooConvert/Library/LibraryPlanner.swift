import Foundation

struct LibraryPlanner {
    let snapshot: Snapshot

    func plan(for inputs: [DeviceInput]) -> [LibraryTitlePlan] {
        var byTitle: [String: LibraryTitlePlan] = [:]
        for input in inputs {
            for game in input.library.games where TitleIDs.isValid(game.titleID) {
                var entry = byTitle[game.titleID] ?? LibraryTitlePlan(title: game.titleID, name: game.name, customName: nil, artwork: [], mods: [], sourcePackages: [:], lastPlayed: nil, seenOn: [])
                if !game.customName.isEmpty { entry.customName = game.customName }
                if entry.sourcePackages.isEmpty { entry.sourcePackages = game.inputs.filter { !$0.value.isEmpty } }
                entry.mods = Array(Set(entry.mods + game.mods)).sorted()
                if let played = game.lastPlayed, played > (entry.lastPlayed ?? .distantPast) { entry.lastPlayed = played }
                entry.artwork += artwork(of: game, input: input)
                if !entry.seenOn.contains(input.device.id) { entry.seenOn.append(input.device.id) }
                byTitle[game.titleID] = entry
            }
            if !input.device.kind.isMac { addPhoneTitles(input, into: &byTitle) }
        }
        return byTitle.values.sorted { $0.title < $1.title }
    }

    private func artwork(of game: OldLibraryGame, input: DeviceInput) -> [ArtworkPlan] {
        var found: [ArtworkPlan] = []
        for (slot, choice) in [("hero", game.hero), ("thumbnail", game.thumbnail)] {
            guard let choice, choice.kind == "imported", let file = choice.file else { continue }
            let url = input.files.macSupport("NS Port Builder/artwork/custom/\(game.id)/\(file)")
            found.append(ArtworkPlan(slot: slot, device: input.device.id, file: snapshot.relative(url), present: Files.isRegular(url), focusX: choice.focusX, focusY: choice.focusY))
        }
        return found
    }

    private func addPhoneTitles(_ input: DeviceInput, into byTitle: inout [String: LibraryTitlePlan]) {
        let games = input.files.documents.appendingPathComponent("games")
        for title in Files.names(in: games).filter(TitleIDs.isValid).map(TitleIDs.normalized) {
            var entry = byTitle[title] ?? LibraryTitlePlan(title: title, name: title, customName: nil, artwork: [], mods: [], sourcePackages: [:], lastPlayed: nil, seenOn: [])
            let cover = Files.folder(named: title, in: input.files.documents.appendingPathComponent("Banners")).appendingPathComponent("custom.jpg")
            if Files.isRegular(cover) { entry.artwork.append(ArtworkPlan(slot: "cover", device: input.device.id, file: snapshot.relative(cover), present: true, focusX: 0.5, focusY: 0.5)) }
            let mods = input.files.iosGameFolder(title).appendingPathComponent("mods")
            let found = Files.names(in: mods).filter { !$0.hasPrefix(".") && Files.isDirectory(mods.appendingPathComponent($0)) }
            entry.mods = Array(Set(entry.mods + found)).sorted()
            if !entry.seenOn.contains(input.device.id) { entry.seenOn.append(input.device.id) }
            byTitle[title] = entry
        }
    }
}
