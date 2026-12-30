import BurrowCore
import PotooAppModel
import SwiftUI

extension FriendsModel {
    @discardableResult
    func forwardAndServe(_ message: Message, to scope: Scope) async -> Bool {
        let sent = await forward(message, to: scope)
        if sent, !message.attachments.isEmpty { ServingWindow.open() }
        return sent
    }
}

struct ForwardSheet: View {
    let message: Message
    @State var model: FriendsModel

    var body: some View {
        NavigationStack {
            SendPicker(ownName: ChatTitle.saved.text) { scope in
                await model.forwardAndServe(message, to: scope)
            } top: {
            }
            .navigationTitle("Forward Message")
            .failureAlert(model.failure) { model.failure = nil }
        }
    }
}
