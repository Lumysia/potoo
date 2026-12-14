import PotooAppModel
import PotooInterface
import SwiftUI

/// Adds a player, or changes one's name and picture; removing a player is at the bottom, as
/// deleting is in a console's user settings.
struct PlayerEditor: View {
    let players: PlayersModel
    let editing: Player?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var avatar: PlayerAvatar
    @State private var isConfirmingRemoval = false

    init(players: PlayersModel, editing: Player?) {
        self.players = players
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _avatar = State(initialValue: editing?.avatar ?? players.nextAvatar)
    }

    private var keptName: String? { Player.name(name) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PlayerAvatarView(avatar: avatar, size: 96)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                } footer: {
                    if editing?.isOnline == true {
                        Text("Friends see this name and picture too.")
                    }
                }
                Section("Picture") {
                    AvatarAnimalPicker(avatar: $avatar)
                    AvatarColorPicker(avatar: $avatar)
                }
                if let editing, players.players.count > 1 {
                    Section {
                        Button("Remove Player", role: .destructive) { isConfirmingRemoval = true }
                    } footer: {
                        Text(editing.isOnline
                            ? "Removes this player’s saves, library and settings from this device and signs them out of their online identity here. Saves in iCloud and their other devices aren’t affected."
                            : "Removes this player’s saves, library and settings from this device.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(editing == nil ? Text("Add Player") : Text("Edit Player"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton(editing == nil ? "Add" : "Done") { await save() }
                        .disabled(keptName == nil)
                }
            }
            .confirmationDialog("Remove \(editing?.name ?? "")?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                AsyncButton("Remove Player", role: .destructive) {
                    guard let editing else { return }
                    await players.remove(editing.id)
                    dismiss()
                }
            } message: {
                Text("This can’t be undone.")
            }
        }
        .busyScope()
        .sheetSize()
    }

    private func save() async {
        guard let keptName else { return }
        if let editing {
            await players.edit(editing.id, name: keptName, avatar: avatar)
        } else {
            _ = await players.add(name: keptName, avatar: avatar)
        }
        if players.failure == nil { dismiss() }
    }
}

private struct AvatarAnimalPicker: View {
    @Binding var avatar: PlayerAvatar

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 12)], spacing: 12) {
            ForEach(PlayerAvatar.animals, id: \.self) { animal in
                let choice = PlayerAvatar(animal: animal, color: avatar.color)
                Button {
                    avatar = choice
                } label: {
                    PlayerAvatarView(avatar: choice, size: 48)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(Color.accentColor, lineWidth: animal == avatar.animal ? 3 : 0)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(AnimalName.name(animal)))
                .accessibilityAddTraits(animal == avatar.animal ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

private struct AvatarColorPicker: View {
    @Binding var avatar: PlayerAvatar

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 10)], spacing: 10) {
            ForEach(PlayerAvatar.colors, id: \.self) { color in
                Button {
                    avatar = PlayerAvatar(animal: avatar.animal, color: color)
                } label: {
                    Circle()
                        .fill((PlayerAvatarView.colors[color] ?? .gray).gradient)
                        .frame(width: 30, height: 30)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(Color.primary, lineWidth: color == avatar.color ? 2 : 0)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ColorName.name(color)))
                .accessibilityAddTraits(color == avatar.color ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

/// VoiceOver names of the registered animals and colours.
enum AnimalName {
    static func name(_ animal: String) -> LocalizedStringResource {
        switch animal {
        case "cat": "Cat"
        case "dog": "Dog"
        case "hare": "Rabbit"
        case "tortoise": "Tortoise"
        case "bird": "Bird"
        case "fish": "Fish"
        case "lizard": "Lizard"
        case "ladybug": "Ladybug"
        case "ant": "Ant"
        default: "Animal"
        }
    }
}

enum ColorName {
    static func name(_ color: String) -> LocalizedStringResource {
        switch color {
        case "blue": "Blue"
        case "orange": "Orange"
        case "green": "Green"
        case "pink": "Pink"
        case "purple": "Purple"
        case "teal": "Teal"
        case "red": "Red"
        case "yellow": "Yellow"
        case "indigo": "Indigo"
        case "mint": "Mint"
        default: "Color"
        }
    }
}
