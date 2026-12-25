import PotooAppModel
import PotooInterface
import SwiftUI

struct LiveDot: View {
    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 7))
            .foregroundStyle(Theme.online)
            .accessibilityHidden(true)
    }
}

struct PlayingFor: View {
    let since: Date

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text("Playing for \(Duration.seconds(max(60, context.date.timeIntervalSince(since))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))")
        }
    }
}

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

struct SeatFaces: View {
    let seats: [Seat]
    var size: CGFloat = 20

    var body: some View {
        if !seats.isEmpty {
            HStack(spacing: -size * 0.3) {
                ForEach(seats.prefix(3), id: \.number) { seat in
                    PersonIconView(person: seat.person, size: size)
                        .background(.background, in: .circle)
                        .overlay(Circle().stroke(.background, lineWidth: 1.5))
                }
            }
            .accessibilityHidden(true)
        }
    }
}
