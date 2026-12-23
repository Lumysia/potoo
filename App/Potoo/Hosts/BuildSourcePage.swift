import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// One source of games, made like a friend's page: what it is and how it is doing, the games that
/// come from it, the name a host has on this person's devices, and the way to remove it.
struct BuildSourcePage: View {
    let model: BuildHostsModel
    let id: BuildSource.ID
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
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
        .onAppear { name = model.person(id)?.nickname ?? "" }
        .onChange(of: model.person(id)?.nickname) { _, new in name = new ?? "" }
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
                    LabeledContent("Name") {
                        TextField("Name", text: $name, prompt: Text(verbatim: person.profile.name))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                            .onSubmit { Task { await model.rename(id, to: name) } }
                            .controllerField()
                    }
                } footer: {
                    Text("Only you see this name. Leave it empty to use the name the host gives itself.")
                }
            }
            if !source.games.isEmpty {
                Section {
                    ForEach(source.games, id: \.title) { game in
                        Text(verbatim: game.name.resolved(for: Locale.preferredLanguages))
                    }
                } header: {
                    Text("\(source.games.count) Games")
                }
            }
            Section {
                Button(role: .destructive) {
                    remove(source)
                } label: {
                    Text(verbatim: source.removeLabel)
                }
                .formRowButtons()
                .controllerFocus { remove(source) }
            }
        }
    }

    private func remove(_ source: BuildSource) {
        Task { removing = await model.removal(of: source) }
    }
}
