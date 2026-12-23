import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// Where a mod goes: one of the player's chats, their own devices first.
struct ModShareSheet: View {
    let model: ModsModel
    let item: WorkshopItem
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    ForEach(chats, id: \.self) { scope in
                        Button {
                            share(with: scope)
                        } label: {
                            Label {
                                Text(verbatim: scope == .own ? String(localized: "My Devices") : title(of: scope).text)
                            } icon: {
                                ChatAvatarView(scope: scope, size: 32)
                            }
                        }
                        .tint(.primary)
                        .controllerFocus { share(with: scope) }
                    }
                } footer: {
                    Text("The mod’s files are sent with it. It appears in the chat and on the game’s Mods page, ready to get.")
                }
                .formRowButtons()
            }
            .disabled(model.isSharing)
            .overlay {
                if model.isSharing { ProgressView("Sending…") }
            }
            .navigationTitle(Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages)))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
        .sheetSize()
    }

    /// The player's own devices, then every chat they can write in, then friends without one.
    private var chats: [Scope] {
        guard let burrow = app.identity.burrow else { return [] }
        let directory = burrow.friends.directory
        let listed = burrow.conversations.list.items.map(\.id).filter { scope in
            switch scope {
            case .own: false
            case .pair: true
            case .group(let id): directory.groups[id]?.myRole != nil
            }
        }
        let others = directory.friends.map { Scope.pair($0.id) }.filter { !listed.contains($0) }
        return ([.own] + listed + others).filter { !app.hostPeople.contains($0) }
    }

    private func share(with scope: Scope) {
        Task {
            if await model.share(item, with: audience(of: scope)) { dismiss() }
        }
    }

    private func title(of scope: Scope) -> ChatTitle {
        app.identity.burrow?.conversations.list.title(of: scope) ?? .unknownGroup
    }

    private func audience(of scope: Scope) -> Audience {
        switch scope {
        case .own: .ownDevices
        case .pair(let person): .people([PotooInterface.PersonID(person.description)])
        case .group(let group): .group(PotooInterface.GroupID(group.description))
        }
    }
}
