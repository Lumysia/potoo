import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// Shows what the app presents as a sheet over this view. All of it goes through one sheet,
    /// so the system closes the page in front before it opens the next.
    func presentedSheet(of app: AppModel, hasRoomForPopovers: Bool, onScreen: Binding<PresentationStyle?>, profileOrigin: Binding<Namespace.ID?>) -> some View {
        modifier(SheetPresenter(app: app, hasRoomForPopovers: hasRoomForPopovers, onScreen: onScreen, profileOrigin: profileOrigin))
    }
}

extension EnvironmentValues {
    /// Whether the window is wide enough that a list opened from a toolbar is a popover.
    @Entry var hasRoomForPopovers = false
    /// How what is on screen now is shown, until it has gone. The system drops a popover presented
    /// while a sheet still leaves, and the other way round, so each waits for the other.
    @Entry var presentationOnScreen: Binding<PresentationStyle?> = .constant(nil)
}

enum PresentationStyle {
    case sheet
    case popover
}

private struct SheetPresenter: ViewModifier {
    let app: AppModel
    let hasRoomForPopovers: Bool
    @Binding var onScreen: PresentationStyle?
    @Binding var profileOrigin: Namespace.ID?

    private var sheet: AppPresentation? {
        switch onScreen == .popover ? nil : app.presented {
        case .confirmation: nil
        case .downloads where hasRoomForPopovers: nil
        case let presented: presented
        }
    }

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { sheet }, set: { if $0 == nil, let sheet { app.dismiss(sheet) } })) {
            profileOrigin = nil
            onScreen = nil
        } content: { sheet in
            PresentedSheet(sheet: sheet, app: app, profileOrigin: profileOrigin)
                .launchFeedback(app.play, inFront: app.presented == sheet)
                .onAppear { onScreen = .sheet }
        }
    }
}

private struct PresentedSheet: View {
    let sheet: AppPresentation
    let app: AppModel
    let profileOrigin: Namespace.ID?
    @Environment(\.sheetOrigins) private var origins

    var body: some View {
        switch sheet {
        case .me:
            MeSheet(identity: app.identity)
                .sheetSize()
                .growsFrom(.me(app.section), in: origins)
        case .identity:
            IdentitySheet(model: app.identity)
                .sheetSize()
        case .play(let panel):
            PlayPanelView(panel: panel, play: app.play)
                .sheetSize()
        case .downloads:
            DownloadsView(model: app.downloads, showsDone: true)
                .sheetSize()
        case .addGame:
            AddGameView(model: app.addGame(), hosts: app.identity.burrow.map { app.buildHosts(on: $0) })
                .sheetSize()
                .growsFrom(app.library.isEmpty ? nil : .addGame, in: origins)
        case .addFriend:
            if let burrow = app.identity.burrow {
                AddFriendView(model: app.friends(on: burrow))
                    .sheetSize()
                    .growsFrom(.addFriend, in: origins)
            }
        case .newMoment:
            if let burrow = app.identity.burrow {
                MomentComposer(model: app.moments(on: burrow), mode: .post(.text))
                    .sheetSize()
                    .growsFrom(.newMoment, in: origins)
            }
        case .gameSettings(let request):
            #if os(macOS)
            GameSettingsSheet(request: request, app: app)
                .inputLayer()
            #endif
        case .profile(let person):
            FriendProfileSheet(person: person)
                .sheetSize()
                .growsFrom(.picture, in: profileOrigin)
        case .confirmation:
            EmptyView()
        }
    }
}
