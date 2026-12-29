import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct MessageInfoTarget: Identifiable, Hashable {
    let id: MessageID
}

struct MessageInfoView: View {
    let id: MessageID
    let view: ConversationView
    let friends: FriendsModel
    @Environment(\.dismiss) private var dismiss
    @State private var shownPerson: PersonID?
    @State private var isBlocked = false

    private var message: Message? { view.messages.first { $0.id == id } }

    private var isWorthChecking: Bool {
        ShownStatus.isWorthChecking(message, directory: friends.burrow.friends.directory, isOffline: friends.isOffline)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let message {
                    let info = MessageInfo(message, directory: friends.burrow.friends.directory)
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: message.preview)
                                .lineLimit(4)
                            Text(verbatim: ChatDates.heading(for: message.sentAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if isBlocked, isWorthChecking {
                        Section {
                            Label("Potoo can’t reach its servers from this network. Try another network, or turn your VPN on or off.", systemImage: "wifi.exclamationmark")
                        }
                    }
                    people(info.read, title: Text("Read"))
                    people(info.delivered, title: Text("Delivered"))
                    people(info.waiting, title: Text("Not Delivered Yet"))
                }
            }
            .navigationTitle(Text("Message Info"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .defaultButton { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
            }
            .navigationDestination(item: $shownPerson) { person in
                FriendProfilePage(person: PersonRef(person))
                    .controllerBack()
            }
            .task(id: isWorthChecking) {
                isBlocked = false
                guard isWorthChecking else { return }
                let report = await friends.burrow.network.check()
                if !Task.isCancelled { isBlocked = report.isBlocked }
            }
            .onChange(of: message == nil) { _, gone in
                if gone { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func people(_ rows: [MessageInfo.Row], title: Text) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    ReceiptRow(row: row) { shownPerson = row.person }
                }
            } header: {
                title
            }
        }
    }
}

private struct ReceiptRow: View {
    let row: MessageInfo.Row
    let show: () -> Void

    static let pictureSide: CGFloat = 36

    var body: some View {
        if row.known != nil {
            Button(action: show) { label }
                .buttonStyle(.wholeArea)
                .controllerFocus(action: show)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 12) {
            picture
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.name.text)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !row.sharesReceipts {
                    Text("Read Receipts Off")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let readAt = row.readAt {
                Text(verbatim: ChatDates.heading(for: readAt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            if row.known != nil {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var picture: some View {
        if let known = row.known {
            PersonAvatarView(person: known, size: Self.pictureSide)
        } else {
            PlayerAvatarView(avatar: .derived(of: row.person), size: Self.pictureSide)
        }
    }
}
