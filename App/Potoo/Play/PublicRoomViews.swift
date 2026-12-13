import PotooAppModel
import PotooInterface
import SwiftUI

struct FriendRoomRows: View {
    let play: PlayModel
    @State private var problem: Reason?

    var body: some View {
        ForEach(play.friendRooms, id: \.pass.room) { room in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: room.host.rawValue)
                        .font(.headline)
                    if play.fits(room) {
                        Text("\(room.players) of \(room.capacity) players")
                    } else {
                        Text("Your version differs from this room’s")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                Spacer()
                Button("Join") { Task { problem = await play.join(room.pass) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!play.fits(room) || room.players >= room.capacity)
            }
        }
        .failureAlert($problem)
    }
}

struct FriendRoomsView: View {
    let play: PlayModel

    var body: some View {
        List {
            if play.friendRooms.isEmpty {
                ContentUnavailableView("No Friends’ Rooms", systemImage: "person.2", description: Text("When a friend opens a room for this game, it appears here."))
            } else {
                FriendRoomRows(play: play)
            }
        }
        .navigationTitle("Friends’ Rooms")
    }
}

struct PublicRoomsView: View {
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @State private var listings: [PublicRoomListing]?

    var body: some View {
        List {
            Section {
                Button {
                    path.append(.publicConsent(.create))
                } label: {
                    Label("Create Public Room", systemImage: "plus.circle")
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
                        .swipeActions {
                            Button("Hide", role: .destructive) {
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
            } footer: {
                Text("Only rooms with your exact version and gameplay mods are listed.")
            }
        }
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
        Form {
            Section {
                Label("Strangers see the game, the name you use in this room and when you play.", systemImage: "eye")
                Label("The host passes along all of this game’s traffic, and everyone connects through relays, so nobody sees anyone’s IP address.", systemImage: "arrow.triangle.branch")
                Label("You use a one-time identity here. Your friends, devices and online identity stay hidden, and the identity ends with the room.", systemImage: "person.crop.circle.badge.questionmark")
                Label("The host approves each player and can remove anyone. You can hide a room or a player on this device.", systemImage: "hand.raised")
            } header: {
                Text("Playing with Strangers")
            }
            switch purpose {
            case .create:
                Section {
                    Stepper(value: $capacity, in: RoomModel.capacities) {
                        LabeledContent("Player Limit", value: capacity.formatted())
                    }
                    Button("Agree and Create Room") {
                        Task {
                            if let room = await play.openPublicRoom(capacity: capacity) { path.append(.room(room)) }
                        }
                    }
                }
            case .join(let listing):
                Section {
                    Button("Agree and Ask to Join") { Task { await play.join(listing) } }
                } footer: {
                    Text("The game starts once the host lets you in.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Public Room")
    }
}
