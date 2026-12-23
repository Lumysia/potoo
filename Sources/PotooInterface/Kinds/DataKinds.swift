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
        Unshared<GameRecord>.self,
        BoardLabel.self,
        Unshared<BoardLabel>.self,
        DeviceDetails.self,
    ]

    /// The kind in `all` with this name.
    public static func kind(named name: String) -> (any DataKind.Type)? {
        all.first { $0.descriptor.name == name }
    }

    /// A registry holding every kind in `all`.
    public static func registry() throws(Reason) -> Registry<DataKindEntry> {
        try Registry(all.map { DataKindEntry($0) })
    }
}
