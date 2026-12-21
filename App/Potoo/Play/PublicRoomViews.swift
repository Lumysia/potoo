import PotooAppModel
import PotooInterface
import SwiftUI

struct FriendRoomRows: View {
    let play: PlayModel
    @State private var problem: Reason?

    var body: some View {
        ForEach(play.friendRooms, id: \.room.pass.room) { entry in
            FriendRoomRow(entry: entry) { problem = await play.join(entry.room.pass) }
        }
        .failureAlert($problem)
    }
}

/// A friend's room for a game: who hosts it, how full it is or what keeps this device out, and
/// Join while nothing does.
struct FriendRoomRow: View {
    let entry: FriendRoomEntry
    let join: () async -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                PersonNameText(person: entry.room.host)
                    .font(.headline)
                detail
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            AsyncButton("Join", action: join)
                .buttonStyle(.borderedProminent)
                .controllerFocus(entry.room.pass.room, shape: .capsule)
                .disabled(!entry.isJoinable)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let reason = entry.unavailable {
            Text(reason.message)
        } else if let part = entry.mismatch {
            Text(part.message)
        } else {
            switch entry.room.phase {
            case .waiting: Text("Waiting to start · \(entry.room.players) of \(entry.room.capacity) players")
            case .playing: Text("Playing · \(entry.room.players) of \(entry.room.capacity) players")
            }
        }
    }
}

struct FriendRoomsView: View {
    let play: PlayModel

    var body: some View {
        SettingsForm {
            if play.friendRooms.isEmpty {
                ContentUnavailableView("No Friends’ Rooms", systemImage: "person.2", description: Text("When a friend opens a room for this game, it appears here."))
            } else {
                FriendRoomRows(play: play)
            }
        }
        .controllerFocusGroup()
        .navigationTitle("Friends’ Rooms")
    }
}

struct PublicRoomsView: View {
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @State private var listings: [PublicRoomListing]?

    var body: some View {
        SettingsForm {
            Section {
                if let room = play.hostedRoom, room.kind == .public {
                    HostedRoomLink(room: room, path: $path)
                } else {
                    Button {
                        path.append(.publicConsent(.create))
                    } label: {
                        Label("Create Public Room", systemImage: "plus.circle")
                    }
                    .controllerFocus(PlayPanelPage.publicConsent(.create)) { path.append(.publicConsent(.create)) }
                    .disabled(play.hostedRoom != nil)
                }
            } footer: {
                if let room = play.hostedRoom, room.kind != .public {
                    Text("You can host one room at a time. Close your room for \(room.spec.gameName) to open a public one.")
                }
            }
            Section {
                if let listings, listings.isEmpty {
                    Text("No public rooms for your version of this game right now.")
                        .foregroundStyle(.secondary)
                } else if let listings {
                    ForEach(listings, id: \.id) { listing in
                        Button {
                            path.append(.publicConsent(.join(listing)))
                        } label: {
                            LabeledContent(listing.details.gameName) {
                                Text("\(listing.details.openSeats) open")
                            }
                        }
                        .controllerFocus(listing.id) { path.append(.publicConsent(.join(listing))) }
                        .rowActions {
                            Button("Hide", systemImage: "eye.slash", role: .destructive) {
                                Task {
                                    await play.hide(listing)
                                    self.listings = await play.publicRooms()
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
        }
        .controllerFocusGroup()
        .navigationTitle("Public Rooms")
        .task { listings = await play.publicRooms() }
        .refreshable { listings = await play.publicRooms() }
    }
}

struct PublicConsentView: View {
    enum Purpose: Hashable {
        case create
        case join(PublicRoomListing)
    }

    let play: PlayModel
    let purpose: Purpose
    @Binding var path: [PlayPanelPage]
    @State private var capacity = 4

    var body: some View {
        SettingsForm {
            Section {
                Label("Strangers see the game, the name you use in this room and when you play.", systemImage: "eye")
                Label("The host passes along all of this game’s traffic, and everyone connects through relays, so nobody sees anyone’s IP address.", systemImage: "arrow.triangle.branch")
                Label("You use a one-time identity here. Your friends, devices and online identity stay hidden, and the identity ends with the room.", systemImage: "person.crop.circle.badge.questionmark")
                Label("The host approves and removes players.", systemImage: "hand.raised")
            } header: {
                Text("Playing with Strangers")
            }
            switch purpose {
            case .create:
                Section {
                    Stepper(value: $capacity, in: RoomModel.capacities) {
                        LabeledContent("Player Limit", value: capacity.formatted())
                    }
                    AsyncButton("Agree and Create Room") {
                        if let room = await play.openPublicRoom(capacity: capacity) { path.show(room) }
                    }
                    .controllerFocus(purpose)
                }
            case .join(let listing):
                Section {
                    AsyncButton("Agree and Ask to Join") { await play.join(listing) }
                        .controllerFocus(purpose)
                }
            }
        }
        .busyScope()
        .controllerFocusGroup()
        .navigationTitle("Public Room")
    }
}
