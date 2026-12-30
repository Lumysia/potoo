import AVFoundation
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct SharedGameView: View {
    let calls: CallModel
    let game: SharedGame
    @State private var screen = GameScreen()
    @State private var watched: WatchedGame?
    @State private var mayPlay = false
    @State private var showsControls = true
    @State private var showsLeaveHint = false
    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    #else
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    #endif
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private static let patience = Duration.seconds(4)
    private static let hinting = Duration.seconds(8)

    private var takesPad: Bool {
        #if os(macOS)
        mayPlay && appearsActive
        #else
        mayPlay
        #endif
    }

    var body: some View {
        page
            .task {
                if let watched = await calls.watch(game) {
                    self.watched = watched
                    for await picture in watched.pictures { screen.show(picture, of: watched) }
                }
                if !Task.isCancelled { dismiss() }
            }
            .task(id: watched != nil) {
                guard let watched else { return }
                for await mayPlay in watched.mayPlay { self.mayPlay = mayPlay }
            }
            .task(id: takesPad) {
                guard takesPad, let watched else { return }
                await play(watched)
                watched.hold(PadState())
            }
            .task(id: mayPlay) {
                showsLeaveHint = mayPlay
                guard mayPlay, (try? await Task.sleep(for: Self.hinting)) != nil else { return }
                showsLeaveHint = false
            }
            .animation(.smooth(duration: 0.25), value: showsLeaveHint)
            .callFailure(calls, inFront: true)
            .onDisappear {
                if calls.watching == game { calls.watching = nil }
            }
    }

    private var picture: some View {
        GameScreenView(screen: screen)
            .overlay {
                if watched == nil { ProgressView() }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: game.name))
    }

    #if os(macOS)
    private var page: some View {
        picture
            .background(Theme.scrim)
            .navigationTitle(Text(verbatim: game.name))
            .navigationSubtitle(Text(verbatim: app.callName(of: game.from)))
            .toolbar {
                ToolbarItem { CallControls(calls: calls, side: 28) }
            }
            .overlay(alignment: .bottom) { leaveHint }
            .controllerCommands(isEnabled: mayPlay) { _ in true }
    }
    #else
    private var page: some View {
        NavigationStack {
            picture
                .ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.scrim, ignoresSafeAreaEdges: .all)
                .contentShape(.rect)
                .onTapGesture { withAnimation { showsControls.toggle() } }
                .overlay(alignment: .bottom) { leaveHint }
                .overlay {
                    if !controlsShown { SpeakingFaces(calls: calls) }
                }
                .navigationTitle(Text(verbatim: game.name))
                .navigationSubtitle(Text(verbatim: app.callName(of: game.from)))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                            .controllerFocus(isInBar: true, shape: .circle) { command in press(command) { dismiss() } }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Mute Microphone", systemImage: calls.isMuted ? "mic.slash.fill" : "mic.fill", action: toggleMute)
                            .controllerFocus(isInBar: true, shape: .circle) { command in press(command, toggleMute) }
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityAddTraits(calls.isMuted ? .isSelected : [])
                    }
                }
                .toolbarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarVisibility(controlsShown ? .visible : .hidden, for: .navigationBar)
        }
        .statusBarHidden(!controlsShown)
        .persistentSystemOverlays(.hidden)
        .controllerCommands { command in
            if mayPlay { return true }
            guard command == .back || command == .menu else {
                withAnimation { showsControls = true }
                return false
            }
            dismiss()
            return true
        }
        .inputLayer()
        .preferredColorScheme(.dark)
        .task(id: showsControls) {
            guard showsControls, (try? await Task.sleep(for: Self.patience)) != nil else { return }
            withAnimation { showsControls = false }
        }
    }

    /// VoiceOver keeps them, since it can't tap a picture to bring them back.
    private var controlsShown: Bool { showsControls || hasVoiceOver }

    private func toggleMute() { Task { await calls.setMuted(!calls.isMuted) } }

    private func press(_ command: InputCommand, _ action: () -> Void) -> Bool {
        guard command == .activate, !mayPlay else { return false }
        action()
        return true
    }
    #endif

    /// A controller that plays along hands every button to the game, so the way out is told.
    @ViewBuilder
    private var leaveHint: some View {
        if showsLeaveHint, let buttons = PadState.overlayChordButtons() {
            Text("Hold \(Image(systemName: buttons.first.symbol)) and \(Image(systemName: buttons.second.symbol)) together to leave.")
                .font(.footnote)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(20)
                .transition(.opacity)
                .accessibilityLabel(Text("Hold \(buttons.first.name) and \(buttons.second.name) together to leave."))
        }
    }

    private func play(_ watched: WatchedGame) async {
        var said: PadState?
        var ticks = 0
        var chord = OverlayChordReader()
        while !Task.isCancelled {
            let held = PadState.held() ?? PadState()
            if chord.read(isHeld: PadState.holdsOverlayChord(), at: ProcessInfo.processInfo.systemUptime) { return dismiss() }
            ticks += 1
            if held != said || ticks.isMultiple(of: 3) { watched.hold(held) }
            said = held
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

#if os(macOS)
/// A shared game in a window of its own, so it can go full screen beside everything else.
struct SharedGameWindow: View {
    static let id = "shared-game"

    let app: AppModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let calls = app?.calls, let game = calls.watching {
                SharedGameView(calls: calls, game: game)
                    .id(game.from)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .frame(minWidth: 480, minHeight: 270)
        .onChange(of: app?.calls?.watching == nil) { _, isOver in
            if isOver { dismiss() }
        }
        .onDisappear { app?.calls?.watching = nil }
    }
}
#endif

/// The system's video layer, which decodes the pictures itself.
@MainActor
final class GameScreen {
    let layer = AVSampleBufferDisplayLayer()
    private var needsWhole = true

    init() {
        layer.videoGravity = .resizeAspect
    }

    func show(_ picture: SharedPicture, of game: WatchedGame) {
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            needsWhole = true
        }
        if needsWhole, !picture.isWhole { return game.askForWholePicture() }
        guard let sample = try? picture.sample() else {
            needsWhole = true
            return game.askForWholePicture()
        }
        needsWhole = false
        renderer.enqueue(sample)
    }
}

#if canImport(UIKit)
private struct GameScreenView: UIViewRepresentable {
    let screen: GameScreen

    func makeUIView(context: Context) -> LayerHost { LayerHost(screen.layer) }

    func updateUIView(_ view: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        private let shown: CALayer

        init(_ shown: CALayer) {
            self.shown = shown
            super.init(frame: .zero)
            layer.addSublayer(shown)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shown.frame = bounds
            CATransaction.commit()
        }
    }
}
#else
private struct GameScreenView: NSViewRepresentable {
    let screen: GameScreen

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = screen.layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#endif
