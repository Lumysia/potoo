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
}

struct MomentAvatar: View {
    let person: BurrowCore.PersonID
    let model: MomentsModel
    var size: CGFloat = 40
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players

    var body: some View {
        if let friend = model.person(person) {
            Button {
                app.open(.friend(PotooInterface.PersonID(person.description)))
            } label: {
                PersonAvatarView(person: friend, size: size)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(friend.displayName), Profile"))
        } else if model.isMine(person), let mine = players.active {
            PlayerAvatarView(avatar: mine.avatar, size: size)
                .clipShape(.circle)
        } else {
            PlayerAvatarView(avatar: PlayerAvatar.derived(of: person), size: size)
                .clipShape(.circle)
        }
    }
}
