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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameScreenView(screen: screen)
            .navigationTitle(Text(verbatim: game.name))
            .accessibilityLabel(Text(verbatim: game.name))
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
            .task(id: mayPlay) {
                guard mayPlay, let watched else { return }
                await play(watched)
            }
            .controllerCommands(isEnabled: mayPlay) { _ in true }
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
