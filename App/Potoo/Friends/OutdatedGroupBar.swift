import BurrowCore
import PotooAppModel
import SwiftUI

struct OutdatedGroupBar: View {
    let group: ChatGroup
    let friends: FriendsModel
    @Environment(AppModel.self) private var app
    @State private var isMakingAgain = false

    var body: some View {
        VStack(spacing: 10) {
            Text("This group was made in an older version of Potoo and can’t be used anymore. Create it again to keep chatting.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Create Again") { isMakingAgain = true }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controllerFocus { isMakingAgain = true }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .presentsSheet(isPresented: $isMakingAgain) {
            NewGroupView(model: friends, name: group.name) { app.friendsDestination = .chat($0) }
                .sheetSize()
        }
    }
}
