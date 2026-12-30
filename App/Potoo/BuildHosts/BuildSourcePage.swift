import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct BuildSourcePage: View {
    let model: BuildHostsModel
    let id: BuildSource.ID
    @Environment(\.dismiss) private var dismiss
    @State private var removing: SourceRemoval?

    private var source: BuildSource? { model.sources.first { $0.id == id } }

    var body: some View {
        Group {
            if let source {
                content(source)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .navigationTitle(source?.name ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.followHosts() }
        .removeSourceDialog($removing, model: model)
        .failureAlert(model.failure) { model.failure = nil }
        .failureAlert(Binding(get: { model.problem }, set: { model.problem = $0 }))
    }

    private func content(_ source: BuildSource) -> some View {
        SettingsForm {
            ProfileTop(name: source.name) {
                HostAvatarView(size: 96, symbol: source.symbol)
            } details: {
                Text(verbatim: source.detail)
            } actions: {}
            if source.isPerson, let person = model.person(id) {
                Section {
                    NameField(title: "Name", placeholder: person.profile.name, stored: person.nickname ?? "") { name in
                        await model.rename(id, to: name)
                        return true
                    }
                } footer: {
                    Text("Only you see this name. Leave it empty to use the name the host gives itself.")
                }
            }
            if !source.engines.isEmpty {
                Section {
                    ForEach(source.engines) { offer in
                        LabeledContent {
                            Text(verbatim: source.engines.versionName(of: BuildEngine(engine: offer.id, commit: offer.current)))
                        } label: {
                            Text(verbatim: offer.traits.name)
                        }
                    }
                } header: {
                    Text("Engines")
                } footer: {
                    Text("What this host builds games with. Its owner chooses the versions on that Mac.")
                }
            }
            if !source.games.isEmpty {
                Section {
                    ForEach(source.games, id: \.title) { game in
                        Text(verbatim: game.name.resolved(for: Locale.preferredLanguages))
                    }
                } header: {
                    Text("Your Games from This Host")
                }
            }
            Section {
                Button(role: .destructive) {
                    remove(source)
                } label: {
                    Text(verbatim: source.removeLabel)
                }
                .controllerFocus { remove(source) }
            }
        }
    }

    private func remove(_ source: BuildSource) {
        Task { removing = await model.removal(of: source) }
    }
}
