import PotooAppModel
import PotooInterface
import SwiftUI

/// Find a Value: search the running game's memory for a number on screen, narrow the places
/// down as the number changes, then open the one that is left to change it.
struct ValueSearchView: View {
    @Bindable var model: ValueSearchModel

    var body: some View {
        SettingsForm {
            Section {
                if model.state == nil {
                    Picker("Stored As", selection: $model.kind) {
                        ForEach(ValueKind.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .controllerPicker($model.kind, options: ValueKind.allCases, title: Text("Stored As")) { Text($0.name) }
                } else {
                    LabeledContent("Stored As") { Text(model.kind.name) }
                }
                Picker("Find Places", selection: $model.comparison) {
                    ForEach(model.comparisons, id: \.self) { Text($0.name).tag($0) }
                }
                .controllerPicker($model.comparison, options: model.comparisons, title: Text("Find Places")) { Text($0.name) }
                if model.comparison.takesValue {
                    NumberField("Value", text: $model.text)
                }
            } footer: {
                Text(model.state == nil
                    ? "Enter a number you see in the game, such as your coins. Most numbers are stored as 4 bytes; try Decimal when nothing is found."
                    : "Go back to the game and change the number, then come back and narrow down with its new value, or by how it changed.")
            }
            Section {
                AsyncButton(model.state == nil ? "Search" : "Narrow Down") { await model.go() }
                    .controllerFocus()
                    .disabled(!model.canSearch)
                if model.state != nil {
                    AsyncButton("Start Over") { await model.startOver() }
                        .controllerFocus()
                }
            }
            if let state = model.state {
                Section {
                    if model.places.isEmpty {
                        Text(Self.summary(of: state))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.places) { place in
                            PageLink {
                                FoundPlaceView(model: model, place: place)
                            } label: {
                                PlaceRow(value: place.current, place: place.id, isHeld: model.isHeld(place))
                            }
                        }
                    }
                } header: {
                    Text("\(state.found) Found")
                }
            }
            if !model.held.isEmpty {
                Section {
                    ForEach(model.held) { hold in
                        PlaceRow(value: hold.value, place: hold.id, isHeld: true)
                            .controllerFocus()
                            .rowActions(title: Text(verbatim: hold.id), [
                                Choice(id: "release", title: Text("Release"), systemImage: "lock.open") { Task { await model.release(hold.id) } },
                            ])
                    }
                } header: {
                    Text("Held")
                } footer: {
                    Text("A held place keeps its value until you release it or quit the game.")
                }
            }
        }
        .overlay {
            if !model.isLoaded { ProgressView() }
        }
        .navigationTitle("Find a Value")
        .toolbar {
            ToolbarItem {
                if model.state != nil {
                    AsyncButton("Read Again", systemImage: "arrow.clockwise") { await model.refresh() }
                        .controllerFocus(isInBar: true)
                }
            }
        }
        .animation(.default, value: model.state)
        .task { await model.load() }
        .busyScope()
        .followsGlass()
        .failureAlert($model.failure)
    }

    private static func summary(of state: ValueSearchState) -> LocalizedStringResource {
        if state.found == 0 { return "Nothing matches. Start over, or try another way the number might be stored." }
        if state.hasTooMany { return "Too many places to keep track of. Change the number in the game, then search for its new value." }
        return "Change the number in the game, then narrow down again. The places are listed once \(ValueSearchModel.listed) or fewer are left."
    }
}

private struct PlaceRow: View {
    let value: String?
    let place: String
    let isHeld: Bool

    var body: some View {
        LabeledContent {
            if isHeld {
                Image(systemName: "lock.fill")
                    .accessibilityLabel(Text("Held"))
            }
        } label: {
            Text(verbatim: value ?? "—")
            Text(verbatim: place)
                .font(.caption.monospaced())
        }
    }
}

/// A field for a number that may be negative or have a decimal point, with its name beside it
/// so an empty field does not read as one more button of the form.
private struct NumberField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String

    init(_ title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        #if os(iOS)
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(verbatim: "0"))
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .controllerField()
        }
        #else
        TextField(title, text: $text)
            .autocorrectionDisabled()
            .controllerField()
        #endif
    }
}

/// One found place: set its value once, hold it there, or save that as a cheat.
private struct FoundPlaceView: View {
    let model: ValueSearchModel
    let place: FoundPlace
    @State private var value: String
    @State private var cheatName = ""
    @State private var problem: Reason?
    @State private var isSaved = false

    init(model: ValueSearchModel, place: FoundPlace) {
        self.model = model
        self.place = place
        _value = State(initialValue: place.current ?? place.matched)
    }

    private var current: FoundPlace { model.places.first { $0.id == place.id } ?? place }
    private var isHeld: Bool { model.isHeld(place) }
    private var hasNoValue: Bool { value.allSatisfy(\.isWhitespace) }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Value Now") { Text(verbatim: current.current ?? "—") }
                NumberField("New Value", text: $value)
            }
            Section {
                AsyncButton("Set Once") { problem = await model.write(value, to: place) }
                    .controllerFocus()
                    .disabled(hasNoValue)
                if isHeld {
                    AsyncButton("Release") { await model.release(place.id) }
                        .controllerFocus()
                } else {
                    AsyncButton("Hold at This Value") { problem = await model.hold(place, at: value) }
                        .controllerFocus()
                        .disabled(hasNoValue)
                }
            } footer: {
                if let problem {
                    Text(problem.message)
                        .foregroundStyle(Theme.failure)
                } else {
                    Text("Changing a game’s memory can break the game or its save data. A held value stays until you release it or quit the game.")
                }
            }
            if model.savesCheats {
                Section {
                    TextField("Cheat Name", text: $cheatName)
                        .controllerField()
                    AsyncButton("Save as Cheat") {
                        problem = await model.saveCheat(named: cheatName, holding: value, at: place)
                        isSaved = problem == nil
                    }
                    .controllerFocus()
                    .disabled(hasNoValue || cheatName.allSatisfy(\.isWhitespace))
                } footer: {
                    if isSaved {
                        Text("Saved and turned on. You’ll find it with this game’s cheats.")
                    } else if place.isFixed {
                        Text("A cheat keeps the value there every time you play this version of the game.")
                    } else {
                        Text("The game hands this memory out anew each time it starts, so after a restart the cheat may stop working or change something else. Turn it off if the game misbehaves.")
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: place.id))
        .followsGlass()
    }
}

extension ValueKind {
    var name: LocalizedStringResource {
        switch self {
        case .whole8: "1 Byte"
        case .whole16: "2 Bytes"
        case .whole32: "4 Bytes"
        case .whole64: "8 Bytes"
        case .decimal32: "Decimal"
        case .decimal64: "Decimal, Double Precision"
        }
    }
}

extension ValueComparison {
    var name: LocalizedStringResource {
        switch self {
        case .equal: "Equal To"
        case .notEqual: "Not Equal To"
        case .greater: "Greater Than"
        case .less: "Less Than"
        case .increased: "That Increased"
        case .decreased: "That Decreased"
        case .unchanged: "That Stayed the Same"
        case .changed: "That Changed"
        }
    }
}
