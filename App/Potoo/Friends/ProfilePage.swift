import SwiftUI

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

struct ProfileAction: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () async -> Void

    static let side: CGFloat = 50

    var body: some View {
        ProfileActionName(title: title) {
            AsyncButton(action: action) {
                Label(title, systemImage: systemImage)
                    .contentTransition(.symbolEffect(.replace))
            }
            .glassCircle(side: Self.side, look: .action)
            .controllerFocus(shape: .circle)
        }
    }
}

struct ProfileMenu: View {
    let title: LocalizedStringKey
    let systemImage: String
    let list: ChoiceList

    var body: some View {
        ProfileActionName(title: title) {
            Menu { ChoiceMenu(sections: list.sections) } label: {
                Label(title, systemImage: systemImage)
            }
            .glassCircle(side: ProfileAction.side, look: .action)
            .controllerOpens(list, shape: .circle)
        }
    }
}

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
            Toggle(isOn: Binding(get: { shown }, set: { change($0) })) {
                Label(title, systemImage: systemImage)
                    .symbolVariant(shown ? .fill : .none)
                    .contentTransition(.symbolEffect(.replace))
            }
            .toggleStyle(GlassCircleToggleStyle(side: ProfileAction.side, color: color))
            .controllerFocus(shape: .circle) { change(!shown) }
        }
    }

    private func change(_ value: Bool) {
        pending = value
        Task {
            await set(value)
            pending = nil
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

struct MuteAction: View {
    let isMuted: Bool
    let setMuted: (Bool) async -> Void

    var body: some View {
        ProfileToggle(title: "Mute", systemImage: "bell.slash", color: Theme.mute, isOn: isMuted, set: setMuted)
    }
}
