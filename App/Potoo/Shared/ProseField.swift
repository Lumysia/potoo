import SwiftUI

/// A form's field for free text of any length: a moment, a recovery phrase, a cheat's code. Its
/// title shows inside it until something is typed, and the text starts at the leading edge on
/// every platform. A Mac form sets a field's title beside it as a label and lines the text up
/// with the trailing edge, which suits a short value and puts the cursor of an empty prose
/// field at the far side of its box.
struct ProseField: View {
    let title: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        TextField(title, text: $text, prompt: Text(title), axis: .vertical)
            .labelsHidden()
            .multilineTextAlignment(.leading)
    }
}
