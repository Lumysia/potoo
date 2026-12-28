import PotooInterface

nonisolated public struct DownloadsList: Hashable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        public enum State: Hashable, Sendable {
            case waiting(GameUpdate)
            case preparing(InstallState.Preparation)
        }

        public var id: TitleID
        public var name: String
        public var state: State
    }

    public var installs: [Row]
    public var updates: [Row]

    public var isEmpty: Bool { installs.isEmpty && updates.isEmpty }

    public var batch: UpdateBatch {
        UpdateBatch(updates.compactMap { if case .waiting(let update) = $0.state { update } else { nil } })
    }

    public init(preparing: [Row], games: [Game]) {
        let installed = games.filter(\.isInstalled)
        let owned = Set(installed.map(\.id)), underWay = Set(preparing.map(\.id))
        installs = preparing.filter { !owned.contains($0.id) }
        updates = (preparing.filter { owned.contains($0.id) } + installed.compactMap { game in
            guard !underWay.contains(game.id) else { return nil }
            if let preparation = game.install.preparation { return Row(id: game.id, name: game.name, state: .preparing(preparation)) }
            return game.install.update.map { Row(id: game.id, name: game.name, state: .waiting($0)) }
        }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension AppModel {
    public var downloadsList: DownloadsList {
        DownloadsList(preparing: downloads.tasks.map { DownloadsList.Row(id: $0.id, name: $0.name, state: .preparing($0.preparation)) }, games: library.games)
    }
}
