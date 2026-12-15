import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var confirmingInstall: Game?
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var app = app
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.games.isEmpty {
                NoGamesYet()
            } else {
                library
            }
        }
        .navigationTitle("Library")
        #if os(iOS)
        .toolbarTitleDisplayMode(.inlineLarge)
        #endif
        .meButton()
        .installConfirmation($confirmingInstall)
        .sheet(isPresented: $app.isAddingGame) {
            AddGameView(model: app.addGame())
                .sheetSize()
                .growsFrom(model.games.isEmpty ? nil : .addGame, in: origins)
        }
    }

    private var library: some View {
        let games = model.shown
        return ScrollView {
            VStack(spacing: 32) {
                #if os(macOS)
                Text("Library")
                    .font(.largeTitle.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                #endif
                VStack(spacing: 12) { shortcuts }
                    .buttonStyle(ArtworkPressStyle())
                VStack(spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            (model.filter == .installed ? Text("Installed") : Text("Your Games"))
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("\(games.count) Total")
                                .font(.headline.weight(.regular))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                        Spacer()
                        LibraryViewOptions(model: model)
                            .labelStyle(.iconOnly)
                            .menuIndicator(.hidden)
                            .menuStyle(.button)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .controlSize(.large)
                    }
                    if games.isEmpty {
                        ContentUnavailableView("No Installed Games", systemImage: "arrow.down.circle", description: Text("Games installed on this device appear here."))
                    } else {
                        LazyVStack(spacing: 22) {
                            ForEach(games) { game in
                                GameRow(game: game, primary: actions)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 800)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: model.filter)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.order)
        }
    }

    @ViewBuilder
    private var shortcuts: some View {
        @Bindable var app = app
        let installed = model.games.count(where: \.isInstalled)
        let selected = model.filter == .installed
        Button {
            model.filter = selected ? .all : .installed
        } label: {
            LibraryShortcut(title: "Installed", subtitle: Text("\(installed) of \(model.games.count)"),
                            icon: "gamecontroller.fill", tint: .pink, accessory: selected ? "checkmark.circle.fill" : "chevron.forward")
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        if let task = app.downloads.tasks.first {
            Button {
                app.isShowingDownloads = true
            } label: {
                LibraryShortcut(title: "Downloads", subtitle: Text(task.name), icon: "arrow.down.circle.fill", tint: .blue, active: app.downloads.isActive)
            }
            .popover(isPresented: $app.isShowingDownloads) {
                DownloadsView(model: app.downloads)
                    .popoverSize()
            }
        }
        if app.services.isAvailable(.buildHosts) {
            Button {
                app.open(.addGame)
            } label: {
                LibraryShortcut(title: "Add Game", subtitle: Text("From a Build Host"), icon: "plus.square.on.square.fill", tint: .orange)
            }
            .keyboardShortcut("n")
            .modifier(AddGameSource(namespace: origins))
        }
    }

    private var actions: GameActions {
        GameActions(app: app, confirmingInstall: $confirmingInstall)
    }
}

private struct AddGameSource: ViewModifier {
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace {
            content.matchedTransitionSource(id: SheetOrigin.addGame, in: namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct LibraryShortcut: View {
    let title: LocalizedStringKey
    let subtitle: Text
    let icon: String
    let tint: Color
    var accessory = "chevron.forward"
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint.gradient)
                .symbolEffect(.pulse, isActive: active && !reduceMotion)
                .frame(width: 48, height: 48)
                .shadow(color: tint.opacity(0.27), radius: 6, y: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                subtitle.font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            Image(systemName: accessory)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background {
            ZStack {
                Rectangle().fill(.fill.quaternary)
                LinearGradient(colors: [tint.opacity(scheme == .dark ? 0.38 : 0.19), tint.opacity(0.07)], startPoint: .leading, endPoint: .trailing)
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
        }
        .contentShape(.rect(cornerRadius: 24))
    }
}

/// What Home and the Library say before the device has any game.
struct NoGamesYet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label("No Games Yet", systemImage: "gamecontroller")
        } description: {
            Text("Games you add from a build host appear here.")
        } actions: {
            if app.services.isAvailable(.buildHosts) {
                Button("Add Game") { app.open(.addGame) }
                    .keyboardShortcut("n")
                    .buttonStyle(.borderedProminent)
            } else {
                Text("Adding games from a build host arrives in a later version of Potoo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LibraryViewOptions: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Menu {
            Picker("Show", selection: $model.filter) {
                Text("All Games").tag(LibraryModel.Filter.all)
                Text("Installed").tag(LibraryModel.Filter.installed)
            }
            Picker("Sort By", selection: $model.order) {
                Text("Recently Played").tag(LibraryModel.Order.recent)
                Text("Name").tag(LibraryModel.Order.name)
            }
        } label: {
            Label("View Options", systemImage: "line.3.horizontal.decrease")
        }
    }
}
