import SwiftUI

extension View {
    func rowActions(title: Text, _ choices: [Choice]) -> some View {
        swipeActions {
            ForEach(choices) { ChoiceButton(choice: $0) }
        }
        .contextChoices(ChoiceList(id: "row", title: title, choices: choices))
    }
}
