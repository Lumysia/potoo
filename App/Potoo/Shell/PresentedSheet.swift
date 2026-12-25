import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// All sheets go through this one, so the system closes the page in front before it opens the
    /// next.
    func presentedSheet(of app: AppModel, hasRoomForPopovers: Bool, profileOrigin: Binding<Namespace.ID?>) -> some View {
        modifier(SheetPresenter(app: app, hasRoomForPopovers: hasRoomForPopovers, profileOrigin: profileOrigin))
    }
}

extension EnvironmentValues {
    @Entry var hasRoomForPopovers = false
}

private struct SheetPresenter: ViewModifier {
    let app: AppModel
    let hasRoomForPopovers: Bool
    @Binding var profileOrigin: Namespace.ID?

    private var sheet: AppPresentation? {
        switch app.presented {
        case .confirmation: nil
        case .downloads where hasRoomForPopovers: nil
        case let presented: presented
        }
    }

    func body(content: Content) -> some View {
        content.presentsSheet(item: Binding(get: { sheet }, set: { if $0 == nil, let sheet { app.dismiss(sheet) } })) {
            profileOrigin = nil
        } content: { sheet in
            PresentedSheet(sheet: sheet, app: app, profileOrigin: profileOrigin)
                .launchFeedback(app.play, inFront: app.presented == sheet)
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
            DownloadsView(model: app.downloads, library: app.library, showsDone: true)
                .sheetSize()
        case .addGame:
            AddGameView(model: app.addGame(), hosts: app.identity.burrow.map { app.buildHosts(on: $0) })
                .sheetSize()
                .growsFrom(app.library.isEmpty ? nil : .addGame, in: origins)
        case .addFriend(let code):
            if let burrow = app.identity.burrow {
                AddFriendView(model: app.friends(on: burrow), code: code)
                    .sheetSize()
                    .growsFrom(.addFriend, in: origins)
            }
        case .addBuildHost(let code):
            if let burrow = app.identity.burrow {
                AddBuildHostSheet(model: app.buildHosts(on: burrow), code: code)
                    .sheetSize()
            }
        case .newMoment:
            if let burrow = app.identity.burrow {
                MomentComposer(model: app.moments(on: burrow), mode: .post(.text))
                    .sheetSize()
                    .growsFrom(.newMoment, in: origins)
            }
        case .gameSigning:
            if let signing = app.gameSigning {
                GameSigningSheet(model: signing)
                    .sheetSize()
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
