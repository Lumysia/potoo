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
    @State private var chosenPhotos: [PlayerPhoto] = []
    @State private var isPhotoRejected = false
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
            SettingsForm {
                Section {
                    PlayerAvatarView(avatar: avatar, size: 96)
                        .clipShape(.circle)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $name)
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                    }
                }
                Section {
                    PhotoChooser { image in await choosePhoto(image) }
                    if avatar.photo != nil {
                        Button("Remove Photo", role: .destructive) { avatar.photo = nil }
                    }
                }
                Section("Animal") {
                    AvatarAnimalPicker(avatar: $avatar)
                }
                Section("Color") {
                    AvatarColorPicker(avatar: $avatar)
                }
                if editing != nil, players.players.count > 1 {
                    Section {
                        Button("Remove Player", role: .destructive) { isConfirmingRemoval = true }
                    }
                }
            }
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
            .alert("Couldn’t Use This Photo", isPresented: $isPhotoRejected) {
                Button("OK") {}
            } message: {
                Text("Choose another photo.")
            }
            .confirmationDialog("Remove \(editing?.name ?? "")?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                AsyncButton("Remove Player", role: .destructive) {
                    guard let editing else { return }
                    await players.remove(editing.id)
                    dismiss()
                }
            } message: {
                Text("Their saves, games and settings on this device are deleted.")
            }
        }
        .busyScope()
        .sheetSize()
        .onDisappear {
            for photo in chosenPhotos { players.discardPhoto(photo) }
        }
    }

    private func choosePhoto(_ image: Data) async {
        guard let photo = await players.choosePhoto(image) else {
            isPhotoRejected = true
            return
        }
        chosenPhotos.append(photo)
        avatar.photo = photo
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(PlayerAvatar.animals, id: \.self) { animal in
                let isChosen = animal == avatar.animal
                Button {
                    avatar.animal = animal
                } label: {
                    Image(systemName: "\(animal).fill")
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                        .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(PlayerAvatarView.colors[avatar.color] ?? .gray))
                        .background(isChosen ? AnyShapeStyle((PlayerAvatarView.colors[avatar.color] ?? .gray).gradient) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16).strokeBorder(.primary, lineWidth: isChosen ? 2.5 : 0)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(AnimalName.name(animal)))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

private struct AvatarColorPicker: View {
    @Binding var avatar: PlayerAvatar

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
            ForEach(PlayerAvatar.colors, id: \.self) { color in
                let isChosen = color == avatar.color
                Button {
                    avatar.color = color
                } label: {
                    Circle()
                        .fill((PlayerAvatarView.colors[color] ?? .gray).gradient)
                        .frame(width: 40, height: 40)
                        .overlay {
                            if isChosen {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(4)
                        .overlay {
                            Circle().strokeBorder(.primary, lineWidth: isChosen ? 2.5 : 0)
                        }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ColorName.name(color)))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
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
