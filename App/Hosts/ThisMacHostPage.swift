#if os(macOS)
import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct ThisMacHostPage: View {
    let model: ThisMacHostModel
    let console: SystemFilesModel?
    /// Set for an app that is nothing but the host.
    var quit: (() async -> Void)?

    var body: some View {
        SettingsForm {
            sections
        }
        .busyScope()
        .failureAlert(Binding(get: { model.failure }, set: { model.failure = $0 }))
    }

    @ViewBuilder private var sections: some View {
        ThisMacService(model: model, quit: quit)
        if case .on(let card?) = model.state {
            sharing(card)
        }
        ThisMacEngines(model: model, console: console, needsKeysOnly: quit != nil)
        ThisMacEngineUpdates(model: model)
        if !model.people.isEmpty {
            people
        }
        ThisMacFolders(model: model)
        if case .on = model.state {
            pipelineArchives
        }
    }

    private func sharing(_ card: HostCard) -> some View {
        Section {
            LabeledContent("Name") { Text(verbatim: card.name) }
            FriendCodeRows(title: "Friend Code", route: { .addBuildHost($0) }) { [code = card.friendCode] in FriendCode(code) }
        } header: {
            Text("Share This Mac")
        } footer: {
            Text("Show this code to the person who wants to use this Mac, or send it to them.")
        }
    }

    private var people: some View {
        Section("People") {
            ForEach(model.people) { person in
                HostPersonRow(person: person) { allow in await model.answer(person, allow: allow) }
            }
        }
    }

    private var pipelineArchives: some View {
        Section {
            Toggle("Make Pipeline Archives", isOn: Binding(get: { model.makesPipelineArchives }, set: { on in
                Task { await model.setMakesPipelineArchives(on) }
            }))
        } footer: {
            Text("Compiling takes a long time for big games. With it off, each device builds its own pipelines the first time it plays.")
        }
    }
}

private struct HostPersonRow: View {
    let person: HostPerson
    let answer: (Bool) async -> Void
    @ScaledMetric(relativeTo: .body) private var icon: CGFloat = 34

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: icon))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: person.name)
                Text(person.isAllowed ? "Can build games on this Mac" : "Wants to build games on this Mac")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if person.isAllowed {
                AsyncButton("Remove", role: .destructive) { await answer(false) }
                    .secondaryButton()
                    .controllerFocus()
            } else {
                AsyncButton("Decline") { await answer(false) }
                    .secondaryButton()
                    .controllerFocus()
                AsyncButton("Allow") { await answer(true) }
                    .buttonStyle(.borderedProminent)
                    .controllerFocus()
            }
        }
    }
}
#endif
