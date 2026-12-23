import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct PersonNameText: View {
    let person: PersonRef
    var fallback: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Text(verbatim: Self.name(of: person, fallback: fallback, in: app))
    }

    static func name(of person: PersonRef, fallback: String? = nil, in app: AppModel) -> String {
        guard let id = PersonID(person), let directory = app.identity.burrow?.friends.directory else {
            return fallback ?? person.rawValue
        }
        let known = directory.name(of: id)
        if case .stranger = known, let fallback { return fallback }
        return known.text
    }
}
