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
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                            .controllerField()
                    }
                }
                Section {
                    PhotoChooser { image in await choosePhoto(image) }
                    if avatar.photo != nil {
                        Button("Remove Photo", role: .destructive) { avatar.photo = nil }
                            .controllerFocus { avatar.photo = nil }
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
                            .controllerFocus { isConfirmingRemoval = true }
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
                        .defaultButton()
                        .controllerFocus(isInBar: true)
                        .disabled(keptName == nil)
                }
            }
            .question(isPresented: $isPhotoRejected, style: .alert) {
                ChoiceList(id: "photo-rejected", title: Text("Couldn’t Use This Photo"), message: Text("Choose another photo."), choices: [], startsOnCancel: true, cancelTitle: Text("OK"))
            }
            .question(isPresented: $isConfirmingRemoval) {
                ChoiceList(id: "remove-player", title: Text("Remove \(editing?.name ?? "")?"), message: Text("Their saves, games and settings on this device are deleted."), choices: [
                    Choice(id: "remove", title: Text("Remove Player"), role: .destructive) { Task { await remove() } },
                ], startsOnCancel: true)
            }
        }
        .busyScope()
        .sheetSize()
        .onDisappear {
            for photo in chosenPhotos { players.discardPhoto(photo) }
        }
    }

    private func choosePhoto(_ image: Data?) async {
        guard let image, let photo = await players.choosePhoto(image) else {
            isPhotoRejected = true
            return
        }
        chosenPhotos.append(photo)
        avatar.photo = photo
    }

    private func remove() async {
        guard let editing else { return }
        await players.remove(editing.id)
        dismiss()
    }

    private func save() async {
        guard let keptName else { return }
        let isSaved = if let editing {
            await players.edit(editing.id, name: keptName, avatar: avatar)
        } else {
            await players.add(name: keptName, avatar: avatar) != nil
        }
        if isSaved { dismiss() }
    }
}

private struct AvatarAnimalPicker: View {
    @Binding var avatar: PlayerAvatar

    var body: some View {
        let color = PlayerAvatarView.color(named: avatar.color)
        ChoiceGrid(choices: PlayerAvatar.animals, chosen: $avatar.animal, name: AnimalName.name) { animal, isChosen in
            Image(systemName: "\(animal).fill")
                .resizable()
                .scaledToFit()
                .padding(ChoiceMetrics.side * 0.24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(isChosen ? AnyShapeStyle(Theme.onFill) : AnyShapeStyle(color))
                .background(isChosen ? AnyShapeStyle(color.gradient) : AnyShapeStyle(.fill.tertiary), in: .circle)
        }
    }
}

private struct AvatarColorPicker: View {
    @Binding var avatar: PlayerAvatar

    var body: some View {
        ChoiceGrid(choices: PlayerAvatar.colors, chosen: $avatar.color, name: ColorName.name) { color, _ in
            Circle().fill(PlayerAvatarView.color(named: color).gradient)
        }
    }
}

/// A grid of round choices with a ring around the chosen one, as Reminders offers a list's
/// colour and icon. It fits as many to a row as the width allows.
struct ChoiceGrid<Choice: Hashable, Label: View>: View {
    let choices: [Choice]
    @Binding var chosen: Choice
    let name: (Choice) -> LocalizedStringResource
    @ViewBuilder let label: (Choice, Bool) -> Label

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: ChoiceMetrics.side + 4 * ChoiceMetrics.ring), spacing: 6)], spacing: 6) {
            ForEach(choices, id: \.self) { choice in
                let isChosen = choice == chosen
                Button {
                    chosen = choice
                } label: {
                    label(choice, isChosen)
                        .frame(width: ChoiceMetrics.side, height: ChoiceMetrics.side)
                        .padding(2 * ChoiceMetrics.ring)
                        .overlay {
                            if isChosen { Circle().strokeBorder(.tertiary, lineWidth: ChoiceMetrics.ring) }
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .controllerFocus(shape: .circle) { chosen = choice }
                .accessibilityLabel(Text(name(choice)))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .animation(.snappy(duration: 0.2), value: chosen)
    }
}

enum ChoiceMetrics {
    static let side: CGFloat = 44
    static let ring: CGFloat = 3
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
