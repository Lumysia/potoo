#if os(iOS)
import PotooAppModel
import PotooInterface
import SwiftUI

/// The in-game menu: a panel of Liquid Glass floating over the game, which stays in view around
/// and through it. The menu is a short list; Room and Adjustments open inside the same panel,
/// which grows to hold them. A tap beside the panel goes back to the game.
struct InGameOverlayView: View {
    @Bindable var overlay: InGameOverlayModel
    let play: PlayModel
    @State private var isShown = false
    @State private var isConfirmingQuit = false
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
    private static let margin: CGFloat = 16
    private static let shade = Color.black.opacity(0.4)
    private static let arrival = Animation.spring(duration: 0.42, bounce: 0.3)
    private static let departure = Animation.smooth(duration: 0.2)

    var body: some View {
        GeometryReader { screen in
            ZStack {
                Color.black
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
                .navigationDestination(for: InGameOverlayModel.Page.self) { page($0) }
        }
        .scrollContentBackground(.hidden)
        .environment(\.isOnGlass, true)
        .floatingPanelSize(maximumHeight: height)
        .clipShape(Self.shape)
        .glassEffect(.regular.tint(Self.shade), in: Self.shape)
        .padding(Self.margin)
        .accessibilityAddTraits(.isModal)
        .busyScope()
        .failureAlert($overlay.failure)
    }

    private var menu: some View {
        List {
            rows
                .foregroundStyle(.primary)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .reportsContentHeight()
        .onGlassPage(title: Text(verbatim: overlay.gameName))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .close, action: resume)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .confirmationDialog(Text("Quit \(overlay.gameName)?"), isPresented: $isConfirmingQuit, titleVisibility: .visible) {
            AsyncButton("Quit Game", role: .destructive) { await overlay.quit() }
        } message: {
            Text("Anything not saved in the game is lost.")
        }
    }

    @ViewBuilder
    private var rows: some View {
        if let room = overlay.session.room {
            NavigationLink(value: InGameOverlayModel.Page.room(room)) {
                Label("Room", systemImage: "person.2")
            }
        }
        if app.identity.burrow != nil {
            NavigationLink(value: InGameOverlayModel.Page.friends) {
                Label("Friends", systemImage: "person.2")
            }
        }
        if overlay.adjustments != nil {
            NavigationLink(value: InGameOverlayModel.Page.adjustments) {
                Label("Adjustments", systemImage: "slider.horizontal.3")
            }
        }
        if overlay.cheats != nil {
            NavigationLink(value: InGameOverlayModel.Page.cheats) {
                Label("Cheats", systemImage: "wand.and.stars")
            }
        }
        if overlay.valueSearch != nil {
            NavigationLink(value: InGameOverlayModel.Page.valueSearch) {
                Label("Find a Value", systemImage: "magnifyingglass")
            }
        }
        if overlay.amiibo != nil {
            NavigationLink(value: InGameOverlayModel.Page.amiibo) {
                Label("Scan Amiibo", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        if overlay.offersScreenshot {
            AsyncButton("Take Screenshot", systemImage: "camera") { await play.takeScreenshot() }
        }
        Button("Quit Game", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isConfirmingQuit = true }
            .foregroundStyle(.red)
            .listRowSeparator(.hidden, edges: .bottom)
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
                AmiiboView(model: amiibo) { await play.scanAmiibo($0.file) }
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

private extension View {
    /// A page of the panel: its bar and background stay clear, so the glass is all there is
    /// behind it.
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
