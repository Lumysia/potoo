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
    /// The buttons a page of the guide goes on with: the one it hopes for, and the one that goes on
    /// without it.
    func guideButtons(_ main: GuideButton, _ other: GuideButton? = nil) -> some View {
        modifier(GuideButtons(main: main, other: other))
    }

    func guideContinues(_ guide: GuideModel) -> some View {
        guideButtons(GuideButton(title: "Continue") { await guide.proceed() })
    }

    func guideBar(_ guide: GuideModel, on page: GuidePage) -> some View {
        modifier(GuideBar(guide: guide, page: page))
    }
}

private struct GuideButtons: ViewModifier {
    let main: GuideButton
    let other: GuideButton?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.toolbar {
            if let other {
                ToolbarItem(placement: .cancellationAction) { button(other) }
            }
            ToolbarItem(placement: .confirmationAction) { button(main).defaultButton() }
        }
        #else
        content.safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                button(main)
                    .buttonStyle(.glassProminent)
                    .defaultButton()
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
    @State private var isLeaving = false

    func body(content: Content) -> some View {
        content
            .question(isPresented: $isLeaving) {
                ChoiceList(id: "leave-setup", title: Text("Leave Setup?"), message: Self.wayBack, choices: [
                    Choice(id: "leave", title: Text("Leave Setup"), perform: guide.finishLater),
                ])
            }
            .navigationBarBackButtonHidden(!guide.canGoBack)
            .toolbar {
                if page != .ready, guide.canGoBack {
                    ToolbarItem(placement: Self.leaving) {
                        Button(guide.isReplay ? "Close" : "Leave Setup", action: leave)
                            .controllerFocus(isInBar: true, action: leave)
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

    private func leave() {
        if guide.isReplay { guide.finishLater() } else { isLeaving = true }
    }

    private static var wayBack: Text {
        #if os(macOS)
        Text("What you’ve set up so far is kept. Continue Setup in the Potoo menu goes on from here.")
        #else
        Text("What you’ve set up so far is kept. Continue Setup in Settings goes on from here.")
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
