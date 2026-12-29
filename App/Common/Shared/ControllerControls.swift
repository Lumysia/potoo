import PotooAppModel
import SwiftUI

extension View {
    func controllerPicker<Value: Hashable>(_ selection: Binding<Value>, options: [Value], title: Text, label: @escaping (Value) -> Text) -> some View {
        modifier(PickerStop(selection: selection, options: options, title: title, label: label))
    }

    func controllerStepper<Value: Strideable>(_ value: Binding<Value>, in range: ClosedRange<Value>, step: Value.Stride) -> some View {
        controllerFocus { command in
            guard case .move(let direction) = command, let next = ControllerAdjust.number(value.wrappedValue, in: range, by: step, direction) else { return false }
            value.wrappedValue = next
            return true
        }
    }

    func controllerField() -> some View {
        modifier(OwnFieldStop())
    }

    func controllerField(_ isEditing: FocusState<Bool>.Binding) -> some View {
        modifier(FieldStop(isEditing: { isEditing.wrappedValue }, setEditing: { isEditing.wrappedValue = $0 }))
    }

    func controllerField<Field: Hashable>(_ focus: FocusState<Field?>.Binding, equals value: Field) -> some View {
        modifier(FieldStop(isEditing: { focus.wrappedValue == value }, setEditing: { focus.wrappedValue = $0 ? value : nil }))
    }

    func controllerPanes<Pane: Equatable>(_ selection: Binding<Pane>, in panes: @autoclosure @escaping () -> [Pane]) -> some View {
        controllerCommands { command in
            let step: Int
            switch command {
            case .previousSection: step = -1
            case .nextSection: step = 1
            default: return false
            }
            selection.wrappedValue = ControllerAdjust.neighbour(of: selection.wrappedValue, in: panes(), step)
            return true
        }
    }

    func controllerOpens(_ list: ChoiceList, isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12)) -> some View {
        modifier(MenuStop(list: list, isDefault: isDefault, isInBar: isInBar, shape: shape))
    }

    func contextChoices(_ list: ChoiceList) -> some View {
        contextMenu { ChoiceMenu(sections: list.sections) }
            .environment(\.controllerMenu, list.choices.isEmpty ? nil : list)
    }
}

struct ChoicesMenu<Label: View>: View {
    let list: ChoiceList
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ChoiceMenu(sections: list.sections)
        } label: {
            label
        }
        .controllerOpens(list)
    }
}

private struct MenuStop: ViewModifier {
    let list: ChoiceList
    let isDefault: Bool
    let isInBar: Bool
    let shape: FocusRingShape
    @Environment(\.showChoices) private var showChoices

    func body(content: Content) -> some View {
        content.controllerFocus(isDefault: isDefault, isInBar: isInBar, shape: shape) { command in
            guard command == .activate || command == .menu else { return false }
            showChoices(list)
            return true
        }
    }
}

private struct PickerStop<Value: Hashable>: ViewModifier {
    @Binding var selection: Value
    let options: [Value]
    let title: Text
    let label: (Value) -> Text
    @State private var id = UUID()
    @Environment(\.showChoices) private var showChoices

    func body(content: Content) -> some View {
        content.controllerFocus { command in
            switch command {
            case .move(let direction):
                guard let next = ControllerAdjust.option(after: selection, in: options, direction) else { return false }
                selection = next
                return true
            case .activate:
                showChoices(list)
                return true
            default:
                return false
            }
        }
    }

    private var list: ChoiceList {
        let selection = $selection
        return ChoiceList(id: "picker-\(id)", title: title, choices: options.enumerated().map { index, option in
            Choice(id: "\(index)", title: label(option), isChecked: option == selection.wrappedValue) { selection.wrappedValue = option }
        })
    }
}

private struct OwnFieldStop: ViewModifier {
    @FocusState private var isEditing: Bool

    func body(content: Content) -> some View {
        content
            .focused($isEditing)
            .controllerField($isEditing)
    }
}

private struct FieldStop: ViewModifier {
    let isEditing: () -> Bool
    let setEditing: (Bool) -> Void

    func body(content: Content) -> some View {
        content.controllerFocus { command in
            switch command {
            case .activate where !isEditing():
                setEditing(true)
                return true
            case .back where isEditing():
                setEditing(false)
                return true
            case .move:
                if isEditing() { setEditing(false) }
                return false
            default:
                return false
            }
        }
    }
}
