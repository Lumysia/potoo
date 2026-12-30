#if os(iOS)
import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI
import UIKit

/// Those of the others who talk right now, over a picture. It takes no touches.
struct SpeakingFaces: View {
    let calls: CallModel
    @Environment(AppModel.self) private var app

    private var talking: [PeerDevice] {
        calls.company.people.map(\.peer).filter { calls.isTalking($0) && !app.isMe($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(talking.prefix(3), id: \.self) { peer in
                HStack(spacing: 8) {
                    PersonIconView(person: PersonRef(peer.person), size: 28)
                    Text(verbatim: app.callName(of: peer))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(EdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 13))
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: talking)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Carries the faces above a running game. It is on screen only while someone talks, so a quiet
/// call leaves the game the whole screen to itself.
@MainActor final class SpeakingFacesWindow {
    static let shared = SpeakingFacesWindow()

    private var window: UIWindow?
    private var leaving: Task<Void, Never>?
    private static let lingering = Duration.milliseconds(600)

    func show(_ isTalking: Bool, app: AppModel, players: PlayersModel) {
        leaving?.cancel()
        leaving = nil
        guard isTalking, let calls = app.calls else {
            guard window != nil else { return }
            leaving = Task {
                guard (try? await Task.sleep(for: Self.lingering)) != nil else { return }
                hide()
            }
            return
        }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let host = GameCoverController(rootView: SpeakingFaces(calls: calls).appModels(app, players: players), over: scene.keyWindow?.rootViewController)
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.overrideUserInterfaceStyle = .dark
        window.isUserInteractionEnabled = false
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}
#endif
