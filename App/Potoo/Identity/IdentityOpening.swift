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

/// Stands for what the player asked for until their identity is open, and goes away by itself then.
struct IdentityOpeningSheet: View {
    let identity: IdentityModel

    var body: some View {
        NavigationStack {
            IdentityOpening(identity: identity)
                .safeAreaInset(edge: .bottom) {
                    if identity.canGoOn { goingOn }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { identity.stopWaiting() }
                            .controllerFocus(isInBar: true, shape: .capsule) { identity.stopWaiting() }
                    }
                }
                .controllerFocusGroup()
        }
        .presentationDetents([.medium])
    }

    private var goingOn: some View {
        VStack(spacing: 12) {
            Text("Once it’s open, Potoo checks whether another of your devices has a newer save.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Play Without Checking") { identity.stopWaiting(goingOn: true) }
                .secondaryButton()
                .controllerFocus(shape: .capsule) { identity.stopWaiting(goingOn: true) }
        }
        .padding()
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
