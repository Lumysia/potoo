import PotooInterface

extension PlayersModel {
    /// Whether quitting Potoo now would cut something off: a game, a room, a download that moves,
    /// or games on their way to another folder. A build isn't among them, since this Mac's host
    /// goes on without the app.
    public func isBusy() async -> Bool {
        if moving != nil { return true }
        guard let app else { return false }
        if app.downloads.isMoving { return true }
        if await app.services.sessions.current() != nil { return true }
        return await !app.services.rooms.joined().isEmpty
    }
}
