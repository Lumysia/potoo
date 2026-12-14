import BurrowCore
import SwiftUI

struct FriendCodeRow: View {
    let title: LocalizedStringKey
    let friends: any Friends
    @State private var code: FriendCode?

    var body: some View {
        LabeledContent(title) {
            if let code {
                Text(verbatim: code.description)
                    .font(.body.monospaced())
            } else {
                ProgressView()
            }
        }
        .copyable(code?.description ?? "", sharing: true)
        .disabled(code == nil)
        .task { code = try? await friends.friendCode() }
    }
}
