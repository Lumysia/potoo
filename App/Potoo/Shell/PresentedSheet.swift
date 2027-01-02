import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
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
                .callFailure(app.calls, inFront: app.presented == sheet && app.calls?.watching == nil)
                .addingFailure(of: app.gameFiles, inFront: app.presented == sheet)
                .connectionTestQuestion(app.connectionTestAnswers, inFront: app.presented == sheet)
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
        case .identityOpening:
            IdentityOpeningSheet(identity: app.identity)
                .sheetSize()
        case .play(let panel):
            PlayPanelView(panel: panel, play: app.play)
                .sheetSize()
        case .downloads:
            DownloadsView(app: app, showsDone: true)
                .sheetSize()
        case .buildHosts:
            if let burrow = app.identity.burrow {
                BuildHostsSheet(model: app.buildHosts(on: burrow))
                    .sheetSize()
                    .growsFrom(app.library.isEmpty ? nil : .buildHosts, in: origins)
            }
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
        case .bell:
            BellSheet(bells: app.bells)
                .sheetSize()
        case .devices:
            if let burrow = app.identity.burrow {
                DevicesSheet(model: app.devices(on: burrow))
                    .sheetSize()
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
        case .call:
            if let calls = app.calls {
                CallPage(calls: calls)
                    .sheetSize()
                    #if os(iOS)
                    .presentationDetents([.medium, .large])
                    #endif
                    .growsFrom(.call, in: origins)
            }
        case .playTogether(let chat):
            PlayTogetherSheet(chat: chat)
                .sheetSize()
        case .confirmation:
            EmptyView()
        }
    }
}
