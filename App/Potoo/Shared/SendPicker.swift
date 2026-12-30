import BurrowCore
import PotooAppModel
import SwiftUI

struct SendPicker<Top: View>: View {
    let ownName: String
    let send: (Scope) async -> Bool
    @ViewBuilder let top: Top
    @Environment(\.dismiss) private var dismiss
    @State private var sent: Set<Scope> = []

    var body: some View {
        FriendPicker {
            top
            PickerRow(title: ownName) {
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
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .defaultButton { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func accessory(_ scope: Scope) -> some View {
        if sent.contains(scope) {
            Text("Sent")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            AsyncButton("Send") {
                if await send(scope) { sent.insert(scope) }
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .controllerFocus(shape: .capsule)
        }
    }
}
