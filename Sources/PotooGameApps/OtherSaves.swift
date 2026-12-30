import Foundation
import PotooInterface
import PotooKeeping

/// Shows a game that starts the player's saves of other games, such as an earlier part's.
struct OtherSaves {
    let plan: SessionPlan
    let home: any GameAppHome
    let folder: SessionFolder
    let saves: any SharedSaves

    private var work: URL { folder.url.appendingPathComponent("others", isDirectory: true) }

    func lay() async throws(Reason) {
        defer { try? FileManager.default.removeItem(at: work) }
        var found: [TitleID: URL] = [:]
        for title in await saves.keptTitles() where title != plan.build.title && home.looks(for: title) {
            if let copy = await copy(of: title) { found[title] = copy }
        }
        try await offThePool { [home, found] () throws(Reason) in try home.lay(others: found) }
    }

    /// Nil also when it can't be read, since the game plays without it.
    private func copy(of title: TitleID) async -> URL? {
        let part = SavePart.player(plan.userSlot), copy = work.appendingPathComponent(title.rawValue, isDirectory: true)
        do throws(Reason) {
            guard try await saves.saveReport(of: title, part: part, cloud: nil).local != nil else { return nil }
            try await saves.exportLocalSave(of: title, part: part, to: copy)
            return SaveCopy.save(in: copy)
        } catch {
            return nil
        }
    }
}
