import SwiftUI

extension View {
    /// A row's actions as swipe actions where lists swipe, and as its context menu everywhere,
    /// which a controller's Menu button opens on the row's stop (`contextChoices`), so they are
    /// reachable with a pointer, a keyboard, a controller and VoiceOver too. `title` names the
    /// row in the controller's panel.
    func rowActions(title: Text, _ choices: [Choice]) -> some View {
        swipeActions {
            ForEach(choices) { ChoiceButton(choice: $0) }
        }
        .contextChoices(ChoiceList(id: "row", title: title, choices: choices))
    }
}
