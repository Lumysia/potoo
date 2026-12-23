import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct BlockedView: View {
    let model: FriendsModel

    var body: some View {
        List(model.blocked) { person in
            ProfileButton(person: PotooInterface.PersonID(person.id.description), ring: .rounded(10)) {
                HStack(spacing: 12) {
                    PersonAvatarView(person: person, size: 40)
                    Text(person.displayName)
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Blocked People")
        .overlay {
            if model.blocked.isEmpty {
                ContentUnavailableView("No Blocked People", systemImage: "hand.raised")
            }
        }
    }
}

struct RequestsView: View {
    let model: FriendsModel

    var body: some View {
        List(model.requests) { person in
            HStack(spacing: 12) {
                PersonAvatarView(person: person, size: 40)
                Text(person.displayName)
                Spacer()
                AsyncButton("Decline") { await model.decline(person) }
                    .buttonStyle(.bordered)
                    .controllerFocus(shape: .capsule)
                AsyncButton("Accept") { await model.accept(person) }
                    .buttonStyle(.borderedProminent)
                    .controllerFocus(shape: .capsule)
            }
            .busyScope()
        }
        .navigationTitle("Friend Requests")
        .overlay {
            if model.requests.isEmpty {
                ContentUnavailableView("No Friend Requests", systemImage: "person.crop.circle.badge.checkmark")
            }
        }
    }
}
