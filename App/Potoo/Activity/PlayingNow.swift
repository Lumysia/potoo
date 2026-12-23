import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct GameBadge: View {
    let title: TitleID
    var size: CGFloat = 26
    @Environment(AppModel.self) private var app

    var body: some View {
        let radius = size * 0.3
        Group {
            if let game = app.library.games.first(where: { $0.id == title }) {
                GameCover(game: game, cornerRadius: radius)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(title.tint.gradient)
                    .overlay {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: size * 0.45))
                            .foregroundStyle(Theme.onFill.opacity(0.9))
                    }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct JoinableAction<Label: View>: View {
    let now: FriendsActivity.Now
    @ViewBuilder let label: Label
    @Environment(AppModel.self) private var app

    var body: some View {
        if now.canJoin, let room = now.room {
            Button { app.open(.join(room.pass)) } label: { label }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Joins \(now.person.displayName)’s room"))
                .controllerFocus { app.open(.join(room.pass)) }
        } else {
            ProfileButton(person: PotooInterface.PersonID(now.person.id.description), ring: .rounded(12)) { label }
                .buttonStyle(.plain)
        }
    }
}

struct NowStatus: View {
    let now: FriendsActivity.Now

    var body: some View {
        HStack(spacing: 5) {
            LiveDot()
            if now.canJoin, let room = now.room {
                Text("\(max(0, room.capacity - room.players)) seats open")
            } else {
                PlayingFor(since: now.since)
            }
        }
        .lineLimit(1)
    }
}

struct HostRoomMenu<Label: View>: View {
    @ViewBuilder let label: Label
    @State private var games: [Game] = []
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            if games.isEmpty {
                Text("No Games to Play Together")
            } else {
                ForEach(games) { game in
                    Button(game.name) { Task { await app.play.playTogether(game.id) } }
                }
            }
        } label: {
            label
        }
        .menuIndicator(.hidden)
        .findsGamesToPlayTogether($games)
        .accessibilityLabel(Text("Create Room"))
    }
}

struct PlayingNowStrip: View {
    let activity: FriendsActivity
    let model: MomentsModel
    let showAll: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: showAll) {
                HStack(spacing: 4) {
                    Text("Playing Now")
                        .font(.title3.bold())
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    if let now = app.play.now {
                        Button {
                            Task {
                                if let room = now.room { await app.play.showRoom(room.id) } else { await app.play.bringForward() }
                            }
                        } label: {
                            circle(ring: Theme.online, width: 2.5) {
                                MomentAvatar(person: model.burrow.identity.me, model: model, size: 58, opensProfile: false)
                            } badge: {
                                GameBadge(title: now.title)
                            } name: {
                                now.room == nil ? Text("Playing") : Text("In a Room")
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(now.room == nil ? Text("Playing") : Text("In a Room"))
                        .accessibilityHint(now.room == nil ? Text("Goes back to the game") : Text("Shows the room"))
                    } else {
                        HostRoomMenu {
                            circle(ring: Color.secondary.opacity(0.3), width: 2) {
                                MomentAvatar(person: model.burrow.identity.me, model: model, size: 58, opensProfile: false)
                            } badge: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Theme.onFill)
                                    .frame(width: 24, height: 24)
                                    .background(.tint, in: .circle)
                            } name: {
                                Text("Host Room Short")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                    }
                    ForEach(activity.playingNow) { now in
                        JoinableAction(now: now) {
                            circle(ring: now.canJoin ? Theme.online : Color.secondary.opacity(0.3), width: now.canJoin ? 2.5 : 2) {
                                PersonAvatarView(person: now.person, size: 58)
                            } badge: {
                                GameBadge(title: now.title)
                            } name: {
                                Text(now.person.displayName)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(now.person.displayName), \(now.gameName)"))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func circle(ring: Color, width: CGFloat, @ViewBuilder avatar: () -> some View, @ViewBuilder badge: () -> some View, @ViewBuilder name: () -> some View) -> some View {
        VStack(spacing: 6) {
            avatar()
                .frame(width: 66, height: 66)
                .overlay(Circle().inset(by: width / 2).stroke(ring, lineWidth: width))
                .overlay(alignment: .bottomTrailing) {
                    badge()
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(ActivityStyle.page, lineWidth: 2.5)
                        }
                        .offset(x: 3, y: 3)
                }
            name()
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: 66)
        }
        .contentShape(.rect)
    }
}

struct ActivitySidebar: View {
    let activity: FriendsActivity
    let model: MomentsModel

    var body: some View {
        VStack(spacing: ActivityStyle.gap) {
            if !activity.playingNow.isEmpty {
                SidebarCard(title: "Playing Now") {
                    PlayingNowRows(activity: activity)
                }
            }
            let weekly = activity.playedThisWeek()
            if !weekly.isEmpty {
                SidebarCard(title: "Friends Are Playing") {
                    FriendsPlayingRows(weekly: weekly, model: model)
                }
            }
        }
    }
}

private struct SidebarCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 4)
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider().padding(.leading, 70) }
                    row
                }
            }
        }
        .padding(.vertical, 6)
        .activityCard()
    }
}

struct PlayingNowRows: View {
    let activity: FriendsActivity
    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(activity.playingNow) { now in
            HStack(spacing: 12) {
                JoinableAction(now: now) {
                    HStack(spacing: 12) {
                        PersonAvatarView(person: now.person, size: 40)
                            .overlay(alignment: .bottomTrailing) {
                                GameBadge(title: now.title, size: 22)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(ActivityStyle.card, lineWidth: 2)
                                    }
                                    .offset(x: 4, y: 4)
                            }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(now.person.displayName)
                                .font(.subheadline.weight(.semibold))
                            Text(now.gameName)
                                .lineLimit(1)
                            NowStatus(now: now)
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                if now.canJoin, let room = now.room {
                    Button("Join") { app.open(.join(room.pass)) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .fontWeight(.semibold)
                        .accessibilityLabel(Text("Join \(now.person.displayName)"))
                        .controllerFocus(shape: .capsule) { app.open(.join(room.pass)) }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
        }
    }
}

struct FriendsPlayingRows: View {
    let weekly: [FriendsActivity.Weekly]
    let model: MomentsModel
    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(weekly) { game in
            Button {
                app.open(.game(game.title))
            } label: {
                HStack(spacing: 12) {
                    GameBadge(title: game.title, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(game.gameName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            FacePile(people: Array(game.friends.prefix(3)), model: model, size: 18, ring: ActivityStyle.card)
                            Text("\(game.friends.count) friends")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .controllerFocus { app.open(.game(game.title)) }
            .disabled(!app.library.games.contains { $0.id == game.title })
        }
    }
}

struct PlayingNowPage: View {
    let activity: FriendsActivity
    let model: MomentsModel

    var body: some View {
        List {
            if !activity.playingNow.isEmpty {
                Section("Playing Now") {
                    PlayingNowRows(activity: activity)
                        .listRowInsets(EdgeInsets())
                }
            }
            let weekly = activity.playedThisWeek()
            if !weekly.isEmpty {
                Section("Friends Are Playing") {
                    FriendsPlayingRows(weekly: weekly, model: model)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
        .overlay {
            if activity.playingNow.isEmpty, activity.playedThisWeek().isEmpty {
                ContentUnavailableView("No Friends Playing", systemImage: "gamecontroller", description: Text("When friends play or open a room, they show here."))
            }
        }
        .navigationTitle("Playing Now")
        .toolbarTitleDisplayMode(.inline)
    }
}
