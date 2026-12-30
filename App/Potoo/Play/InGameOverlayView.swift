#if os(iOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct InGameOverlayView: View {
    @Bindable var overlay: InGameOverlayModel
    let play: PlayModel
    @State private var isShown = false
    @State private var asking: ChoiceList?
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = ConcentricRectangle(corners: .concentric(minimum: 34), isUniform: true)
    private static let margin: CGFloat = 16
    private static let shade = Theme.scrim.opacity(0.4)
    private static let arrival = Animation.spring(duration: 0.42, bounce: 0.3)
    private static let departure = Animation.smooth(duration: 0.2)

    var body: some View {
        GeometryReader { screen in
            ZStack {
                Theme.scrim
                    .opacity(isShown ? 0.2 : 0)
                    .ignoresSafeArea()
                    .onTapGesture(perform: resume)
                    .accessibilityHidden(true)
                if isShown {
                    panel(fitting: screen.size.height - 2 * Self.margin)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace.combined(with: .scale(0.86))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(Self.arrival) { isShown = true }
        }
    }

    private func panel(fitting height: CGFloat) -> some View {
        NavigationStack(path: $overlay.path) {
            menu
                .navigationDestination(for: InGameOverlayModel.Page.self) { page($0).controllerBack() }
        }
        .controllerFocusGroup()
        .choicePanelHost()
        .scrollContentBackground(.hidden)
        .environment(\.isOnGlass, true)
        .floatingPanelSize(maximumHeight: height)
        .clipShape(Self.shape)
        .glassEffect(.regular.tint(Self.shade), in: Self.shape)
        .padding(Self.margin)
        .accessibilityAddTraits(.isModal)
        .busyScope()
        .failureAlert($overlay.failure)
        .callFailure(app.calls, inFront: app.calls?.watching == nil)
    }

    private var menu: some View {
        List {
            rows
                .foregroundStyle(.primary)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .reportsContentHeight()
        .controllerCommands(isFallback: true) { command in
            guard command == .back || command == .menu else { return false }
            resume()
            return true
        }
        .question(asking) { asking = nil }
        .onGlassPage(title: Text(verbatim: overlay.gameName))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .close, action: resume)
                    .keyboardShortcut(.cancelAction)
                    .controllerFocus(isInBar: true, shape: .circle, action: resume)
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        if let calls = app.calls, calls.call != nil {
            HStack(spacing: 10) {
                Button { overlay.path.append(.call) } label: {
                    HStack(spacing: 6) {
                        CallFaces(calls: calls, size: 34)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.wholeArea)
                .controllerFocus { overlay.path.append(.call) }
                .accessibilityLabel(Text("Voice call"))
                .accessibilityHint(Text("Shows who is in the call"))
                CallControls(calls: calls)
            }
        }
        if let room = overlay.session.room {
            link(.room(room)) { Label("Room", systemImage: "person.2") }
        }
        if app.identity.burrow != nil {
            link(.friends) { Label("Friends", systemImage: "person.2") }
                .badge(app.friendsBadge)
        }
        if overlay.adjustments != nil {
            link(.adjustments) { Label("Adjustments", systemImage: "slider.horizontal.3") }
        }
        if overlay.cheats != nil {
            link(.cheats) { Label("Cheats", systemImage: "wand.and.stars") }
        }
        if overlay.valueSearch != nil {
            link(.valueSearch) { Label("Find a Value", systemImage: "magnifyingglass") }
        }
        if overlay.amiibo != nil {
            link(.amiibo) { Label("Scan Amiibo", systemImage: "dot.radiowaves.left.and.right") }
        }
        if overlay.offersScreenshot {
            AsyncButton("Take Screenshot", systemImage: "camera") { await play.takeScreenshot() }
                .controllerFocus()
        }
        Button("Quit Game", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: askToQuit)
            .foregroundStyle(Theme.destructive)
            .controllerFocus(action: askToQuit)
            .listRowSeparator(.hidden, edges: .bottom)
        if let chord = ControllerInput.shared.overlayChord {
            Text("Hold \(Image(systemName: chord.first.symbol)) and \(Image(systemName: chord.second.symbol)) together to open this menu with a controller.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)
                .accessibilityLabel(Text("Hold \(chord.first.name) and \(chord.second.name) together to open this menu with a controller."))
        }
    }

    private func link(_ page: InGameOverlayModel.Page, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: page, label: label)
            .controllerFocus { overlay.path.append(page) }
    }

    private func askToQuit() {
        let quit = Choice(id: "quit", title: Text("Quit Game"), role: .destructive) { Task { await overlay.quit() } }
        asking = ChoiceList(id: "quit", title: Text("Quit \(overlay.gameName)?"), message: Text("Anything not saved in the game is lost."), choices: [quit], startsOnCancel: true)
    }

    @ViewBuilder
    private func page(_ page: InGameOverlayModel.Page) -> some View {
        switch page {
        case .room(let id):
            RoomView(model: play.room(id), play: play, inGame: true)
                .onGlassPage()
        case .adjustments:
            if let adjustments = overlay.adjustments {
                SettingsView(model: adjustments)
                    .onGlassPage()
            }
        case .friends:
            if let burrow = app.identity.burrow {
                InGameFriendsView(overlay: overlay, model: app.friends(on: burrow))
                    .onGlassPage(title: Text("Friends"))
            }
        case .call:
            if let calls = app.calls {
                CallView(calls: calls, isInGameMenu: true)
                    .onGlassPage()
            }
        case .chat(let scope):
            if let burrow = app.identity.burrow {
                ConversationScreen(friends: app.friends(on: burrow), scope: scope)
                    .onGlassPage()
                    .fillsPresentationHeight()
            }
        case .cheats:
            if let cheats = overlay.cheats {
                CheatsView(model: cheats)
            }
        case .valueSearch:
            if let search = overlay.valueSearch {
                ValueSearchView(model: search)
            }
        case .amiibo:
            if let amiibo = overlay.amiibo {
                FeaturePage.amiibo(amiibo)
            }
        }
    }

    private func resume() {
        withAnimation(Self.departure) {
            isShown = false
        } completion: {
            Task { await play.closeOverlay() }
        }
    }
}

extension View {
    func onGlassPage(title: Text? = nil) -> some View {
        modifier(GlassPage(title: title))
    }
}

private struct GlassPage: ViewModifier {
    let title: Text?

    func body(content: Content) -> some View {
        if let title {
            page(content).navigationTitle(title)
        } else {
            page(content)
        }
    }

    private func page(_ content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .containerBackground(.clear, for: .navigation)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
}
#endif
