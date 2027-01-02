import PotooAppModel
import PotooInterface
import SwiftUI

/// What a page that needs the online identity shows while it opens, and when it couldn't be opened.
struct IdentityOpening: View {
    let identity: IdentityModel

    var body: some View {
        if let reason = identity.openingFailure {
            ContentUnavailableView {
                Label("Couldn’t Open Your Online Identity", systemImage: "exclamationmark.triangle")
            } description: {
                Text(reason.message)
                Text(verbatim: reason.logged)
                    .font(.footnote)
                    .textSelection(.enabled)
            } actions: {
                AsyncButton("Try Again") { await identity.openAgain() }
                    .defaultButton()
            }
        } else {
            ProgressView("Opening your online identity…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct IdentityOpeningRows: View {
    let identity: IdentityModel

    var body: some View {
        Section("Online Identity") {
            if let reason = identity.openingFailure {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Couldn’t Open Your Online Identity")
                    Text(reason.message)
                        .foregroundStyle(.secondary)
                    Text(verbatim: reason.logged)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                AsyncButton("Try Again") { await identity.openAgain() }
                    .controllerFocus()
            } else {
                LabeledContent("Opening your online identity…") { ProgressView() }
            }
        }
    }
}
