import Foundation
import Observation
import PotooInterface

/// Shows the setup guide where a device needs it and remembers how far it has come.
@Observable
final class GuideKeeper {
    private static let log = Log("guide")

    private(set) var guide: GuideModel?
    private(set) var progress: GuideProgress?
    @ObservationIgnored var ended: () -> Void = {}
    @ObservationIgnored private var saving: Task<Void, Never>?
    private let players: any Players

    init(players: any Players) {
        self.players = players
    }

    /// Hands a player's part of the app that was just opened to the guide on screen, or starts the
    /// guide on a device that hasn't finished it.
    func opened(_ app: AppModel) async {
        if let guide {
            await app.identity.settled()
            return await guide.adopt(app)
        }
        guard progress == nil else { return }
        let stored = await players.guide()
        progress = stored
        guard stored.standing == .open else { return }
        await app.identity.settled()
        await show(app, resuming: stored)
    }

    func show(_ app: AppModel, continuing: Bool) async {
        guard guide == nil else { return }
        await app.identity.settled()
        guard guide == nil else { return }
        var resumed = continuing ? progress : nil
        resumed?.standing = .open
        await show(app, resuming: resumed)
    }

    func mayAskForNotices() async -> Bool {
        for await isOver in Observations({ self.guide == nil }) where isOver { break }
        return progress?.asksForNotices ?? true
    }

    /// Returns once what there is to remember is stored.
    func saved() async {
        await saving?.value
    }

    private func show(_ app: AppModel, resuming progress: GuideProgress?) async {
        let guide = GuideModel(app, resuming: progress, save: { [weak self] in self?.save($0) }, end: { [weak self] in self?.end() })
        await guide.adopt(app)
        self.guide = guide
    }

    private func end() {
        guide = nil
        ended()
    }

    private func save(_ progress: GuideProgress) {
        guard progress != self.progress else { return }
        self.progress = progress
        saving = Task { [saving, players] in
            await saving?.value
            if case .failure(let reason) = await outcome({ () async throws(Reason) in try await players.setGuide(progress) }) {
                Self.log.problem("not stored: \(reason)")
            }
        }
    }
}
