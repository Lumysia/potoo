import SwiftUI

struct PickedRow<Label: View>: View {
    let isPicked: Bool
    let pick: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: pick) {
            HStack {
                label
                Spacer(minLength: 0)
                if isPicked { PickedMark() }
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .controllerFocus(action: pick)
    }
}

struct PickedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }
}
