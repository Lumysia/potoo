import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

extension PersonName {
    var text: String {
        switch self {
        case .me: String(localized: "You")
        case .friend(let name), .known(let name): name
        case .stranger(let shortCode): shortCode
        }
    }
}

extension MomentsModel {
    func displayName(of person: BurrowCore.PersonID, ownName: String?) -> String {
        isMine(person) ? (ownName ?? String(localized: "You")) : name(of: person).text
    }

    func names(of people: [BurrowCore.PersonID]) -> String {
        people.map { name(of: $0).text }.formatted(.list(type: .and))
    }
}

struct MomentAvatar: View {
    let person: BurrowCore.PersonID
    let model: MomentsModel
    var size: CGFloat = 40
    var opensProfile = true
    @Environment(PlayersModel.self) private var players

    var body: some View {
        if let friend = model.person(person) {
            if opensProfile {
                ProfileButton(person: PotooInterface.PersonID(person.description)) {
                    PersonAvatarView(person: friend, size: size)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(friend.displayName), Profile"))
            } else {
                PersonAvatarView(person: friend, size: size)
            }
        } else if model.isMine(person), let mine = players.active {
            PlayerAvatarView(avatar: mine.avatar, size: size)
                .clipShape(.circle)
        } else {
            PlayerAvatarView(avatar: PlayerAvatar.derived(of: person), size: size)
                .clipShape(.circle)
        }
    }
}

struct FacePile: View {
    let people: [BurrowCore.PersonID]
    let model: MomentsModel
    var size: CGFloat = 26
    var ring: Color = Theme.scrim.opacity(0.55)

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(people.prefix(5), id: \.self) { person in
                MomentAvatar(person: person, model: model, size: size, opensProfile: false)
                    .overlay(Circle().stroke(ring, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }
}
