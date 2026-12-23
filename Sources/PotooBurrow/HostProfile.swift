import BurrowCore
import Foundation

/// A profile travels with a friend code lookup, so a device knows a host before the host has sent
/// it anything.
public enum HostProfile {
    public static let field = "potoo.host"

    public static func isHost(_ profile: Profile) -> Bool {
        profile.appFields[field] != nil
    }

    public static func marked(_ profile: Profile) -> Profile {
        var profile = profile
        profile.appFields[field] = Data("1".utf8)
        return profile
    }

    public static func mark(_ burrow: Burrow) async throws(BurrowError) {
        let profile = await burrow.identity.myProfile()
        guard !isHost(profile) else { return }
        try await burrow.identity.updateProfile(marked(profile))
    }
}
