import BurrowCore
import PotooInterface
import PotooAppModel
import SwiftUI

/// A person's name as the friend directory knows it, the same one the Friends list shows. Someone
/// the directory doesn't know (a stranger in a public room) shows `fallback`, the name they use
/// there, or their short code when there is none.
struct PersonNameText: View {
    let person: PotooInterface.PersonID
    var fallback: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Text(verbatim: Self.name(of: person, fallback: fallback, in: app))
    }

    static func name(of person: PotooInterface.PersonID, fallback: String? = nil, in app: AppModel) -> String {
        guard let id = BurrowCore.PersonID(person.rawValue), let directory = app.identity.burrow?.friends.directory else {
            return fallback ?? person.rawValue
        }
        let known = directory.name(of: id)
        if case .stranger = known, let fallback { return fallback }
        return known.text
    }
}
