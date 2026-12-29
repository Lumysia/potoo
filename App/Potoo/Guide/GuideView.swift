import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// Shows the setup guide while there is one: over the window on a Mac, in place of the app on
    /// iPhone and iPad.
    func setupGuide(_ players: PlayersModel) -> some View {
        modifier(SetupGuide(players: players))
    }
}

private struct SetupGuide: ViewModifier {
    let players: PlayersModel

    private var shown: GuideModel? {
        switch players.phase {
        case .opening, .ready, .movingGames: players.guide
        case .choosing, .removingData, .failed: nil
        }
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content.presentsSheet(item: Binding(get: { shown }, set: { if $0 == nil { shown?.finishLater() } })) { guide in
            GuideView(guide: guide, players: players)
                .sheetSize(width: PresentationSize.guideWidth)
        }
        #else
        if let shown {
            GuideView(guide: shown, players: players)
                .controllerFocusGroup()
                .choicePanelHost()
                .background { WindowInput().accessibilityHidden(true) }
                .presentationWindow()
        } else {
            content
        }
        #endif
    }
}

private struct GuideView: View {
    let guide: GuideModel
    let players: PlayersModel

    var body: some View {
        NavigationStack(path: Binding(get: { guide.path }, set: { guide.goBack(to: $0) })) {
            GuidePageView(page: .welcome, guide: guide, players: players)
                .controllerCommands { $0 == .back }
                .navigationDestination(for: GuidePage.self) { page in
                    GuidePageView(page: page, guide: guide, players: players)
                        .controllerBack()
                        .controllerCommands(isEnabled: !guide.canGoBack) { $0 == .back }
                }
        }
        .busyScope()
        .disabled(players.app == nil)
        .interactiveDismissDisabled()
        .playerSwitching(players)
        .appModels(guide.parts.app, players: players)
        .task(id: ObjectIdentifier(guide.parts.app)) { await guide.follow() }
    }
}

struct GuideButton {
    let title: LocalizedStringKey
    var isEnabled = true
    let action: () async -> Void
}

extension View {
    /// The buttons a page of the guide goes on with: the one it hopes for, and the one that leaves
    /// it for later.
    func guideButtons(_ main: GuideButton?, _ other: GuideButton? = nil) -> some View {
        modifier(GuideButtons(main: main, other: other))
    }

    /// Goes on, saying plainly when that leaves the page's step undone.
    func guideContinues(_ guide: GuideModel) -> some View {
        let leaves = guide.leavesUndone
        let button = GuideButton(title: leaves ? "Set Up Later" : "Continue") { await guide.proceed() }
        return guideButtons(leaves ? nil : button, leaves ? button : nil)
    }

    func guideBar(_ guide: GuideModel, on page: GuidePage) -> some View {
        modifier(GuideBar(guide: guide, page: page))
    }
}

private struct GuideButtons: ViewModifier {
    let main: GuideButton?
    let other: GuideButton?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.toolbar {
            if let other {
                ToolbarItem(placement: .cancellationAction) { button(other) }
            }
            if let main {
                ToolbarItem(placement: .confirmationAction) { button(main).defaultButton() }
            }
        }
        #else
        content.safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                if let main {
                    button(main)
                        .buttonStyle(.glassProminent)
                        .defaultButton()
                }
                if let other {
                    button(other).buttonStyle(.glass)
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .inReadingColumn()
        }
        #endif
    }

    private func button(_ button: GuideButton) -> some View {
        AsyncButton(action: button.action) {
            Text(button.title)
                #if os(iOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .disabled(!button.isEnabled)
        .controllerFocus(shape: .capsule)
    }
}

private struct GuideBar: ViewModifier {
    let guide: GuideModel
    let page: GuidePage

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(!guide.canGoBack)
            .toolbar {
                if page != .welcome, page != .ready, guide.canGoBack {
                    ToolbarItem(placement: Self.leaving) {
                        Button(guide.isReplay ? "Close" : "Finish Later", action: guide.finishLater)
                            .controllerFocus(isInBar: true, action: guide.finishLater)
                    }
                }
                #if os(iOS)
                if page != .welcome {
                    ToolbarItem(placement: .principal) { progress.frame(width: 120) }
                }
                #endif
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .safeAreaBar(edge: .top) {
                if page != .welcome { progress.padding(.horizontal, 20).padding(.top, 8) }
            }
            #endif
    }

    private static var leaving: ToolbarItemPlacement {
        #if os(macOS)
        .automatic
        #else
        .topBarTrailing
        #endif
    }

    private var progress: some View {
        ProgressView(value: guide.fraction)
            .animation(.default, value: guide.fraction)
            .accessibilityLabel(Text("Setup Progress"))
    }
}
