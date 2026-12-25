#if os(iOS)
import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    func roomAccessory(section: AppSection) -> some View {
        modifier(RoomAccessoryHost(section: section))
    }
}

private struct FriendsNow {
    let activity: FriendsActivity
    let moments: MomentsModel
}

private enum Shown: Hashable {
    case now(NowPlaying)
    case friends([FriendsActivity.Now])
}

private struct RoomAccessoryHost: ViewModifier {
    let section: AppSection
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins
    @State private var friends: FriendsNow?
    @State private var roomGames: [Game] = []
    @State private var isShowingPlayingNow = false
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        let shown = shown
        content
            .tabViewBottomAccessory(isEnabled: shown != nil) {
                if let shown {
                    RoomAccessory(shown: shown, roomGames: roomGames) { isShowingPlayingNow = true }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .task(id: app.identity.burrow.map(ObjectIdentifier.init)) {
                guard let burrow = app.identity.burrow else {
                    friends = nil
                    return
                }
                let activity = app.friendsActivity(on: burrow)
                friends = FriendsNow(activity: activity, moments: app.moments(on: burrow))
                await activity.follow()
            }
            .findsGamesToPlayTogether($roomGames)
            .presentsSheet(isPresented: $isShowingPlayingNow) {
                if let friends {
                    PlayingNowSheet(activity: friends.activity, model: friends.moments, roomGames: roomGames)
                        .sheetSize()
                        .growsFrom(.playingNow, in: origins)
                }
            }
    }

    private var shown: Shown? {
        if let now = app.play.now { return .now(now) }
        guard section == .activity, width < ActivityStyle.sidebarFrom, let playing = friends?.activity.playingNow, !playing.isEmpty else { return nil }
        return .friends(playing)
    }
}

private struct RoomAccessory: View {
    let shown: Shown
    let roomGames: [Game]
    let showAll: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let isInline = placement == .inline
        Group {
            switch shown {
            case .now(let now):
                NowBar(now: now, isInline: isInline)
            case .friends(let playing):
                FriendsBar(playing: playing, roomGames: roomGames, isInline: isInline, showAll: showAll)
            }
        }
        .padding(.horizontal, isInline ? 8 : 10)
        .controlSize(isInline ? .small : .regular)
    }
}

private struct NowBar: View {
    let now: NowPlaying
    let isInline: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                GameBadge(title: now.title, size: isInline ? 28 : 36)
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .font(.subheadline.weight(.semibold))
                    if !isInline {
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
                if !isInline, let room = now.room {
                    SeatFaces(seats: room.others, size: 24)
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
        Task {
            if let room = now.room { await app.play.showRoom(room.id) } else { await app.play.bringForward() }
        }
    }
}

private struct FriendsBar: View {
    let playing: [FriendsActivity.Now]
    let roomGames: [Game]
    let isInline: Bool
    let showAll: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    var body: some View {
        let rooms = playing.filter { $0.canJoin && $0.room != nil }
        HStack(spacing: 10) {
            Button(action: showAll) {
                HStack(spacing: 10) {
                    pictures(rooms)
                    VStack(alignment: .leading, spacing: 1) {
                        title(rooms)
                            .font(.subheadline.weight(.semibold))
                        if !isInline {
                            detail(rooms)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if rooms.count > 1 {
                        Image(systemName: "chevron.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sheetOrigin(.playingNow, in: origins)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Shows who is playing now"))
            action(rooms)
        }
    }

    private var size: CGFloat { isInline ? 28 : 36 }

    @ViewBuilder
    private func pictures(_ rooms: [FriendsActivity.Now]) -> some View {
        if rooms.count == 1, let only = rooms.first {
            GameBadge(title: only.title, size: size)
        } else if rooms.count > 1 {
            HStack(spacing: -size * 0.45) {
                ForEach(rooms.prefix(3)) { now in
                    GameBadge(title: now.title, size: size)
                        .overlay {
                            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                                .stroke(.background, lineWidth: 1.5)
                        }
                }
            }
            .accessibilityHidden(true)
        } else {
            HStack(spacing: -size * 0.3) {
                ForEach(playing.prefix(3)) { now in
                    PersonAvatarView(person: now.person, size: size)
                        .overlay(Circle().stroke(.background, lineWidth: 1.5))
                }
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func title(_ rooms: [FriendsActivity.Now]) -> some View {
        if rooms.count == 1, let only = rooms.first {
            Text("\(only.person.displayName)’s Room")
        } else if rooms.count > 1 {
            Text("\(rooms.count) rooms open")
        } else {
            Text("\(playing.count) friends playing")
        }
    }

    @ViewBuilder
    private func detail(_ rooms: [FriendsActivity.Now]) -> some View {
        if rooms.isEmpty {
            Text("No open rooms yet")
        } else {
            let names = rooms.count == 1 ? rooms[0].gameName : rooms.map(\.person.displayName).formatted(.list(type: .and))
            let open = rooms.compactMap(\.room).map { max(0, $0.capacity - $0.players) }.reduce(0, +)
            HStack(spacing: 5) {
                LiveDot()
                Text("\(Text(verbatim: names)) · \(Text("\(open) seats open"))")
            }
        }
    }

    @ViewBuilder
    private func action(_ rooms: [FriendsActivity.Now]) -> some View {
        if rooms.count == 1, let only = rooms.first, let room = only.room {
            Button("Join") { app.open(.join(room.pass)) }
                .buttonStyle(.glassProminent)
                .fontWeight(.semibold)
                .accessibilityLabel(Text("Join \(only.person.displayName)"))
        } else if rooms.isEmpty {
            HostRoomMenu(games: roomGames) {
                Label("Host Room Short", systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
        }
    }
}

private struct PlayingNowSheet: View {
    let activity: FriendsActivity
    let model: MomentsModel
    let roomGames: [Game]
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlayingNowPage(activity: activity, model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        HostRoomMenu(games: roomGames) {
                            Label("Host Room Short", systemImage: "plus")
                        }
                    }
                }
                .controllerBack()
        }
        .onChange(of: app.play.panel != nil || app.play.launching != nil) { _, leaving in
            if leaving { dismiss() }
        }
    }
}
#endif
