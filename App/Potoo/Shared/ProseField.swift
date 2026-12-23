import SwiftUI

/// A Mac form lines a titled field up with the trailing edge, which puts an empty prose field's
/// cursor at the far side of its box.
struct ProseField: View {
    let title: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        TextField(title, text: $text, prompt: Text(title), axis: .vertical)
            .labelsHidden()
            .multilineTextAlignment(.leading)
    }
}
