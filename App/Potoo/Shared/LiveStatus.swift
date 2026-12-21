import PotooAppModel
import PotooInterface
import SwiftUI

/// The dot before a status that is going on now, a game being played or a room that is open.
struct LiveDot: View {
    var body: some View {
        Circle()
            .fill(Theme.online)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

/// How long a game has been played, in whole minutes, moving on with the clock.
struct PlayingFor: View {
    let since: Date

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text("Playing for \(Duration.seconds(max(60, context.date.timeIntervalSince(since))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))")
        }
    }
}

/// Who is in the room this device is in, counted with this device.
struct RoomCount: View {
    let room: NowPlaying.Room

    var body: some View {
        if room.others.isEmpty {
            Text("In a Room · just you")
        } else if let capacity = room.capacity {
            Text("In a Room · \(room.players) of \(capacity) players")
        } else {
            Text("In a Room · \(room.players) players")
        }
    }
}
