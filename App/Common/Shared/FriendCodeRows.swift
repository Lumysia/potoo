import BurrowCore
import PotooAppModel
import SwiftUI

struct FriendCodeRows: View {
    let title: LocalizedStringKey
    let route: (FriendCode) -> AppRoute
    let load: @Sendable () async -> FriendCode?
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
        .task { code = await load() }
        if let code {
            let link = route(code).url
            VStack(spacing: 12) {
                QRCodeImage(text: link.absoluteString, width: 120)
                ShareLink(item: link) {
                    Label("Share Link", systemImage: "square.and.arrow.up")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }
}

extension FriendCodeRows {
    init(title: LocalizedStringKey, friends: any Friends) {
        self.init(title: title, route: { .addFriend($0) }) { try? await friends.friendCode() }
    }
}
