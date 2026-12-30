import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct ModShareSheet: View {
    let model: ModsModel
    let item: WorkshopItem
    @Environment(\.dismiss) private var dismiss
    @State private var sent: Set<Scope> = []

    var body: some View {
        NavigationStack {
            FriendPicker {
                Text("The mod’s files are sent with it. It appears in the chat and on the game’s Mods page, ready to get.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
                PickerRow(title: String(localized: "My Devices")) {
                    ChatAvatarView(scope: .own, size: 40)
                } subtitle: {
                } accessory: {
                    accessory(.own)
                }
            } row: { row in
                FriendPickerRow(row: row) { accessory(row.scope) }
            } group: { chat in
                GroupPickerRow(chat: chat) { accessory(chat.id) }
            }
            .busyScope()
            .navigationTitle(Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages)))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .defaultButton { dismiss() }
                }
            }
            .failureAlert(Bindable(model).failure)
        }
        .sheetSize()
    }

    @ViewBuilder
    private func accessory(_ scope: Scope) -> some View {
        if sent.contains(scope) {
            Text("Sent")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            AsyncButton("Send") {
                if await model.share(item, with: audience(of: scope)) { sent.insert(scope) }
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .controllerFocus(shape: .capsule)
        }
    }

    private func audience(of scope: Scope) -> Audience {
        switch scope {
        case .own: .ownDevices
        case .pair(let person): .people([PersonRef(person)])
        case .group(let group): .group(GroupRef(group))
        }
    }
}
