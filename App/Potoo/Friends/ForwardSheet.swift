import BurrowCore
import PotooAppModel
import SwiftUI

struct ForwardSheet: View {
    let message: Message
    @State var model: FriendsModel

    var body: some View {
        NavigationStack {
            SendPicker(ownName: ChatTitle.saved.text) { scope in
                await model.forward(message, to: scope)
            } top: {
            }
            .navigationTitle("Forward Message")
            .failureAlert(model.failure) { model.failure = nil }
        }
    }
}
