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
    case call
    case friends([FriendsActivity.Now])
}

private struct RoomAccessoryHost: ViewModifier {
    let section: AppSection
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins
    @State private var friends: FriendsNow?
    @State private var isShowingPlayingNow = false
    @State private var width: CGFloat = 0
    @Environment(\.verticalSizeClass) private var height

    func body(content: Content) -> some View {
        let shown = shown
        content
            .tabViewBottomAccessory(isEnabled: shown != nil) {
                if let shown {
                    RoomAccessory(shown: shown) { isShowingPlayingNow = true }
                        .inControllerAccessory()
                }
            }
            .controllerAccessory()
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
            .presentsSheet(isPresented: $isShowingPlayingNow) {
                if let friends {
                    PlayingNowSheet(activity: friends.activity, model: friends.moments)
                        .sheetSize()
                        .growsFrom(.playingNow, in: origins)
                }
            }
    }

    private var shown: Shown? {
        if let now = app.play.now { return height == .compact ? nil : .now(now) }
        if app.callSurface == .bar { return height == .compact ? nil : .call }
        guard section == .activity, !ActivityStyle.hasSidebar(width: width, isShort: height == .compact), let playing = friends?.activity.playingNow, !playing.isEmpty else { return nil }
        return .friends(playing)
    }
}

private struct RoomAccessory: View {
    let shown: Shown
    let showAll: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    var body: some View {
        let isInline = placement == .inline
        Group {
            switch shown {
            case .now(let now):
                NowBar(now: now, badge: isInline ? 28 : 36, showsDetail: !isInline, carriesCall: app.callSurface == .bar)
            case .call:
                if let calls = app.calls {
                    CallBar(calls: calls, face: isInline ? 26 : 34, showsDetail: !isInline) { app.present(.call) }
                        .sheetOrigin(.call, in: origins)
                }
            case .friends(let playing):
                FriendsBar(playing: playing, isInline: isInline, showAll: showAll)
            }
        }
        .padding(.horizontal, isInline ? 8 : 10)
        .controlSize(isInline ? .small : .regular)
    }
}

private struct FriendsBar: View {
    let playing: [FriendsActivity.Now]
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
            }
            .buttonStyle(.wholeArea)
            .controllerFocus(shape: .capsule, action: showAll)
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
                .controllerFocus(shape: .capsule) { app.open(.join(room.pass)) }
                .accessibilityLabel(Text("Join \(only.person.displayName)"))
        } else if rooms.isEmpty {
            HostRoomButton {
                Label("Host Room Short", systemImage: "plus")
            }
            .buttonStyle(.glass)
            .controllerFocus(shape: .capsule) { app.present(.playTogether(nil)) }
        }
    }
}

private struct PlayingNowSheet: View {
    let activity: FriendsActivity
    let model: MomentsModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var isLeaving: Bool {
        if case .playTogether = app.presented { return true }
        return app.play.panel != nil || app.play.launching != nil
    }

    var body: some View {
        NavigationStack {
            PlayingNowPage(activity: activity, model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        HostRoomButton {
                            Label("Host Room Short", systemImage: "plus")
                        }
                    }
                }
                .controllerBack()
        }
        .onChange(of: isLeaving) { _, leaving in
            if leaving { dismiss() }
        }
    }
}
#endif
