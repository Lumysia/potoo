import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct ModShareSheet: View {
    let model: ModsModel
    let item: WorkshopItem

    var body: some View {
        NavigationStack {
            SendPicker(ownName: String(localized: "My Devices")) { scope in
                await model.share(item, with: audience(of: scope))
            } top: {
                Text("The mod’s files are sent with it. It appears in the chat and on the game’s Mods page, ready to get.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            .navigationTitle(Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages)))
            .failureAlert(Bindable(model).failure)
        }
        .sheetSize()
    }

    private func audience(of scope: Scope) -> Audience {
        switch scope {
        case .own: .ownDevices
        case .pair(let person): .people([PersonRef(person)])
        case .group(let group): .group(GroupRef(group))
        }
    }
}
