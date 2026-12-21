import SwiftUI

/// The top of a person's or a group's page, as a contact card has it: the picture, the name under
/// it, a line or two about them, and a row of round buttons for what to do with them.
struct ProfileTop<Picture: View, Details: View, Actions: View>: View {
    let name: String
    @ViewBuilder let picture: Picture
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions

    var body: some View {
        Section {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    picture
                    Text(verbatim: name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    VStack(spacing: 2) { details }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)
                .accessibilityElement(children: .combine)
                GlassEffectContainer {
                    HStack(alignment: .top, spacing: 28) { actions }
                }
                .padding(.bottom, 4)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }
}

/// One round glass button of a page's top with its name underneath; the picture gives way to a
/// spinner while the action runs, so the circle keeps its size.
struct ProfileAction: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isProminent = false
    let action: () async -> Void
    @State private var isRunning = false

    static let side: CGFloat = 50

    var body: some View {
        ProfileActionName(title: title) {
            Button {
                guard !isRunning else { return }
                isRunning = true
                Task {
                    await action()
                    isRunning = false
                }
            } label: {
                Label(title, systemImage: systemImage)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(isRunning ? 0 : 1)
                    .frame(width: Self.side, height: Self.side)
                    .contentShape(.circle)
                    .overlay {
                        if isRunning { ProgressView().controlSize(.small) }
                    }
            }
            .buttonStyle(.plain)
            .glassCircle(side: Self.side, isProminent: isProminent)
        }
    }
}

/// A round glass button of a page's top that opens a menu, drawn and named like the others.
struct ProfileMenu<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        ProfileActionName(title: title) {
            Menu { content } label: {
                Label(title, systemImage: systemImage)
                    .frame(width: ProfileAction.side, height: ProfileAction.side)
                    .contentShape(.circle)
            }
            .bareMenu()
            .glassCircle(side: ProfileAction.side)
        }
    }
}

private struct ProfileActionName<Control: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 6) {
            control.font(.title3)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// Mute or Unmute as a page's round button: the bell shows what a tap does.
struct MuteAction: View {
    let isMuted: Bool
    let setMuted: (Bool) async -> Void

    var body: some View {
        ProfileAction(title: isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "bell" : "bell.slash") {
            await setMuted(!isMuted)
        }
    }
}
