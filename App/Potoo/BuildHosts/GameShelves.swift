import PotooAppModel
import PotooInterface
import SwiftUI

/// The games of the build hosts, a section for each, with the page that installs one.
struct GameShelves: View {
    let model: AddGameModel

    var body: some View {
        ForEach(model.shelves) { shelf in
            Section {
                if !shelf.hasCatalog {
                    Text("Waiting for this host to share its games.")
                        .foregroundStyle(.secondary)
                } else if shelf.games.isEmpty, shelf.waiting.isEmpty {
                    Text("This host has no games yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(shelf.games, id: \.title) { game in
                    if model.owned.contains(game.title) {
                        LabeledContent(game.name.resolved()) { Text("In Library") }
                    } else {
                        PageLink {
                            installPage(game.title, on: shelf.host.id)
                        } label: {
                            Text(game.name.resolved())
                        }
                    }
                }
                ForEach(shelf.waiting) { games in
                    WaitingGamesRows(games: games)
                }
            } header: {
                HostHeader(host: shelf.host)
            }
        }
    }

    @ViewBuilder
    private func installPage(_ title: TitleID, on host: PersonRef) -> some View {
        let sources = model.sources(of: title, first: host)
        if !sources.isEmpty {
            InstallPage(sources: sources, model: model)
        }
    }
}

private struct InstallPage: View {
    let sources: [GameSource]
    let model: AddGameModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        InstallPlanView(sources: sources) { plan in
            guard await model.add(plan) else { return }
            dismiss()
        }
    }
}

private struct HostHeader: View {
    let host: BuildHost

    var body: some View {
        HStack {
            Text(host.name)
            if host.status == nil {
                Text("Offline")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
