/// Every data kind the app sends or syncs through Burrow. Startup registers each one with
/// Burrow; a card is looked up by the same name. A new kind is one line here.
public enum DataKinds {
    public static let all: [any DataKind.Type] = [
        HostCatalog.self,
        BuildRequest.self,
        BuildCancel.self,
        BuildAccepted.self,
        BuildChunkReady.self,
        BuildFinished.self,
        PipelineReady.self,
        PipelineFailed.self,
        HeldChunks.self,
        CaptureRequest.self,
        CaptureResult.self,
        HostStatus.self,
        RoomInvite.self,
        PlayingStatus.self,
        RoomStatus.self,
        RoomTicketStatus.self,
        WorkshopEntry.self,
        MomentGame.self,
        CollectionMembership.self,
        FavoriteFriend.self,
        SavePolicy.self,
        InstallIntent.self,
        PlayRecord.self,
        SettingChoice.self,
        FriendActivity.self,
        GameRecord.self,
        DeviceDetails.self,
    ]

    /// The message kinds a person reads in a chat, each drawn by its card. Every other message
    /// kind is traffic between the app and a service, such as a build host, and never shows.
    public static let shownInChats: [any DataKind.Type] = [RoomInvite.self, WorkshopEntry.self]

    /// Whether a message of this kind is traffic no chat shows. A name this app doesn't know is
    /// not: that message came from a newer app and is shown as such.
    public static func isTraffic(named name: String) -> Bool {
        kind(named: name) != nil && !shownInChats.contains { $0.descriptor.name == name }
    }

    /// The kind in `all` with this name.
    public static func kind(named name: String) -> (any DataKind.Type)? {
        all.first { $0.descriptor.name == name }
    }

    /// A registry holding every kind in `all`.
    public static func registry() throws(Reason) -> Registry<DataKindEntry> {
        try Registry(all.map { DataKindEntry($0) })
    }
}
