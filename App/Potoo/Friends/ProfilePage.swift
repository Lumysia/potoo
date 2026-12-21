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

/// One round glass button of a page's top with its name underneath, for something done once:
/// the icon in the accent colour on clear glass, as a contact card's buttons are. The picture
/// gives way to a spinner while the action runs, so the circle keeps its size.
struct ProfileAction: View {
    let title: LocalizedStringKey
    let systemImage: String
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
            .glassCircle(side: Self.side, look: .action)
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
            .glassCircle(side: ProfileAction.side, look: .action)
        }
    }
}

/// A setting as a page's round button, the way Control Center and a call's buttons show one: off
/// it looks like the other actions, on it is filled with `color` and its symbol is filled, and its
/// name stays the same, so a tap visibly changes it. It is a toggle to VoiceOver.
struct ProfileToggle: View {
    let title: LocalizedStringKey
    let systemImage: String
    let color: Color
    let isOn: Bool
    let set: (Bool) async -> Void
    @State private var pending: Bool?

    var body: some View {
        let shown = pending ?? isOn
        ProfileActionName(title: title) {
            Toggle(isOn: Binding(get: { shown }, set: { value in
                pending = value
                Task {
                    await set(value)
                    pending = nil
                }
            })) {
                Label(title, systemImage: systemImage)
                    .symbolVariant(shown ? .fill : .none)
                    .contentTransition(.symbolEffect(.replace))
            }
            .toggleStyle(GlassCircleToggleStyle(color: color))
        }
    }
}

private struct GlassCircleToggleStyle: ToggleStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .frame(width: ProfileAction.side, height: ProfileAction.side)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassCircle(side: ProfileAction.side, look: configuration.isOn ? .on(color) : .action)
        .accessibilityAddTraits(.isToggle)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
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

/// Mute as a page's round toggle, filled in the colour a chat's Mute swipe has while muted.
struct MuteAction: View {
    let isMuted: Bool
    let setMuted: (Bool) async -> Void

    var body: some View {
        ProfileToggle(title: "Mute", systemImage: "bell.slash", color: Theme.mute, isOn: isMuted, set: setMuted)
    }
}
