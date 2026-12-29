import PotooInterface

extension PlayersModel {
    /// Whether quitting Potoo now would cut something off: a game, a room, a download, games on
    /// their way to another folder, or a build this Mac's own host is making.
    public func isBusy() async -> Bool {
        if moving != nil { return true }
        guard let app else { return false }
        if app.downloads.isActive { return true }
        if await app.services.sessions.current() != nil { return true }
        if await !app.services.rooms.joined().isEmpty { return true }
        guard let activity = await app.services.thisMac?.activity() else { return false }
        return activity.paused == nil && activity.jobs.contains(where: \.state.isOpen)
    }
}
