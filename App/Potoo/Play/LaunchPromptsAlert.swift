import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// A launch's questions and its failure, shown by the presentation in front: on the Mac a
    /// window queues an alert behind a sheet it already shows, so only the front one may ask.
    func launchFeedback(_ play: PlayModel, inFront: Bool) -> some View {
        launchPrompts(play.prompts, inFront: inFront)
            .failureAlert(Binding(get: { inFront ? play.failure : nil }, set: { play.failure = $0 }))
    }

    private func launchPrompts(_ prompts: LaunchPrompts, inFront: Bool) -> some View {
        let current = inFront ? prompts.current : nil
        return alert(
            current.map { Text($0.title) } ?? Text(verbatim: ""),
            isPresented: Binding(get: { current != nil }, set: { if !$0 { prompts.dismiss() } }),
            presenting: current
        ) { prompt in
            switch prompt {
            case .save(let question):
                ForEach(question.offers, id: \.choice) { offer in
                    if question.prefersFirstOffer, offer.choice == question.offers.first?.choice {
                        Button { prompts.choose(offer.choice) } label: { Text(offer.label) }
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button { prompts.choose(offer.choice) } label: { Text(offer.label) }
                    }
                }
                Button(role: .cancel) { prompts.choose(nil) } label: {
                    switch question.cancelStyle {
                    case .wait: Text("Wait")
                    case .cancel: Text("Cancel")
                    case .notNow: Text("Not Now")
                    }
                }
            case .warning:
                Button("Play Here") { prompts.decide(true) }
                Button("Cancel", role: .cancel) { prompts.decide(false) }
            }
        } message: { prompt in
            Text(prompt.message)
        }
    }
}

private struct SaveOffer {
    var choice: SaveChoice
    var label: LocalizedStringResource
}

private extension LaunchPrompts.Prompt {
    var title: LocalizedStringResource {
        switch self {
        case .save(.fork): "Which Save Do You Want to Continue?"
        case .save(.cloudBehind): "Your Latest Save Hasn’t Arrived Yet"
        case .save(.cloudUnknown): "iCloud Has a Save This Device Doesn’t Know Yet"
        case .save(.cloudUnavailable): "iCloud Isn’t Available"
        case .warning: "Play Here Anyway?"
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .save(.fork): "This device and iCloud both have progress the other doesn’t. The save you don’t choose is kept as a backup."
        case .save(.cloudBehind): "Another device saved newer progress and iCloud is still bringing it here. Wait for it, or play offline with this device’s save and choose between the two next time."
        case .save(.cloudUnknown): "Its history hasn’t reached this device yet. Wait for it, or choose which save to continue; the other one is kept as a backup."
        case .save(.cloudUnavailable(let reason)): "\(reason.message)"
        case .warning(let reason): "\(reason.message) Both devices’ progress is kept, and you choose which to continue next time."
        }
    }
}

private extension SaveQuestion {
    var offers: [SaveOffer] {
        switch self {
        case .fork(_, let local, let cloud):
            Self.copies(local: local != nil, cloud: cloud != nil)
        case .cloudUnknown(_, let local, _):
            Self.copies(local: local != nil, cloud: true)
        case .cloudBehind:
            [SaveOffer(choice: .offline, label: "Play Offline with This Device’s Save")]
        case .cloudUnavailable:
            [SaveOffer(choice: .offline, label: "Play with This Device’s Save")]
        }
    }

    static func copies(local: Bool, cloud: Bool) -> [SaveOffer] {
        var offers: [SaveOffer] = []
        if cloud { offers.append(SaveOffer(choice: .cloud, label: "Use the iCloud Save")) }
        if local { offers.append(SaveOffer(choice: .local, label: "Use This Device’s Save")) }
        return offers
    }

    enum CancelStyle { case wait, cancel, notNow }

    var cancelStyle: CancelStyle {
        switch self {
        case .cloudBehind, .cloudUnknown: .wait
        case .cloudUnavailable: .cancel
        case .fork: .notNow
        }
    }

    var prefersFirstOffer: Bool {
        if case .cloudUnavailable = self { true } else { false }
    }
}
