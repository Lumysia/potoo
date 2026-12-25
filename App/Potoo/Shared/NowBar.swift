import PotooAppModel
import PotooInterface
import SwiftUI

struct NowBar: View {
    let now: NowPlaying
    let badge: CGFloat
    let showsDetail: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                GameBadge(title: now.title, size: badge)
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .font(.subheadline.weight(.semibold))
                    if showsDetail {
                        HStack(spacing: 5) {
                            LiveDot()
                            detail
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if showsDetail, let room = now.room {
                    SeatFaces(seats: room.others, size: badge * 2 / 3)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(now.room == nil ? Text("Goes back to the game") : Text("Shows the room"))
    }

    @ViewBuilder
    private var title: some View {
        if let room = now.room {
            Text("\(Text(verbatim: room.gameName)) · \(roomName(room))")
        } else {
            Text(verbatim: app.library.games.first { $0.id == now.title }?.name ?? now.title.rawValue)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let room = now.room {
            if let latest = app.play.chat?.latest, let said = latest.said {
                Text("\(count(room)) · \(Text("\(latest.speaker(in: app)): \(said)"))")
            } else {
                RoomCount(room: room)
            }
        } else if let since = now.since {
            PlayingFor(since: since)
        }
    }

    private func roomName(_ room: NowPlaying.Room) -> Text {
        guard !room.isHost else { return Text("Your Room") }
        let seat = room.others.first { $0.person == room.host }
        return Text("\(PersonNameText.name(of: room.host, fallback: seat?.name, in: app))’s Room")
    }

    private func count(_ room: NowPlaying.Room) -> Text {
        if let capacity = room.capacity { Text("\(room.players) of \(capacity)") } else { Text("\(room.players) players") }
    }

    private func open() {
        Self.open(now, in: app)
    }

    static func open(_ now: NowPlaying, in app: AppModel) {
        Task {
            if let room = now.room { await app.play.showRoom(room.id) } else { await app.play.bringForward() }
        }
    }
}
