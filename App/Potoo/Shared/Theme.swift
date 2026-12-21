import SwiftUI

/// Every colour Potoo picks for itself, named by what it means. The accent is not here: views
/// draw it as `.tint`, which each window's root sets. Colours a person chose (a player's animal
/// colour, a device's ring) and colours taken from an id (a game without a cover, a group
/// without a photo) are data and are drawn as they are.
nonisolated enum Theme {
    static let destructive = Color.red
    static let failure = Color.red
    static let warning = Color.orange
    static let success = Color.green
    static let online = Color.green
    static let playing = Color("Playing")
    static let mute = Color.indigo
    static let unread = Color.blue
    static let favorite = Color.yellow
    static let onFill = Color.white
    static let scrim = Color.black
    static let shadow = Color.black
    static let placeholder = Color.gray
}
