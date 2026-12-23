import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// A launch's questions and its failure, shown by the presentation in front: on the Mac a
    /// window queues an alert behind a sheet it already shows, so only the front one may ask.
    func launchFeedback(_ play: PlayModel, inFront: Bool) -> some View {
        modifier(LaunchPromptsAsker(prompts: play.prompts, inFront: inFront))
            .failureAlert(Binding(get: { inFront ? play.failure : nil }, set: { play.failure = $0 }))
    }
}

private struct LaunchPromptsAsker: ViewModifier {
    let prompts: LaunchPrompts
    let inFront: Bool
    @State private var presentation = QuestionPresentation<LaunchPrompts.Prompt>()

    func body(content: Content) -> some View {
        let current = inFront ? prompts.current : nil
        let usesPanel = presentation.usesPanel(for: current)
        return content.alert(
            current.map { Text($0.title) } ?? Text(verbatim: ""),
            isPresented: Binding(get: { current != nil && !usesPanel }, set: { if !$0 { prompts.dismiss() } }),
            presenting: current
        ) { prompt in
            switch prompt {
            case .save(let question, _):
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
            case .warning(let reason):
                Button { prompts.decide(true) } label: { Text(reason.goOnLabel) }
                Button("Cancel", role: .cancel) { prompts.decide(false) }
            }
        } message: { prompt in
            Text(prompt.message(holder: prompts.holder))
        }
        .choicePanel(Binding(get: { usesPanel ? current?.panel(prompts) : nil }, set: { if $0 == nil { prompts.dismiss() } }))
        .asking(current, in: $presentation)
    }
}

private struct SaveOffer {
    var choice: SaveChoice
    var label: LocalizedStringResource
}

private extension LaunchPrompts.Prompt {
    /// The same question as a controller's panel, with the same answers and the same way out.
    func panel(_ prompts: LaunchPrompts) -> ChoiceList {
        switch self {
        case .save(let question, _):
            let choices = question.offers.map { offer in
                Choice(id: String(describing: offer.choice), title: Text(offer.label)) { prompts.choose(offer.choice) }
            }
            let cancel: Text = switch question.cancelStyle {
            case .wait: Text("Wait")
            case .cancel: Text("Cancel")
            case .notNow: Text("Not Now")
            }
            return ChoiceList(id: "launch-save", title: Text(title), message: Text(message(holder: prompts.holder)), choices: choices, startsOnCancel: !question.prefersFirstOffer, cancelTitle: cancel)
        case .warning(let reason):
            let goOn = Choice(id: "go-on", title: Text(reason.goOnLabel)) { prompts.decide(true) }
            return ChoiceList(id: "launch-warning", title: Text(title), message: Text(message(holder: prompts.holder)), choices: [goOn], startsOnCancel: true)
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .save(let question, _): question.title
        case .warning(let reason):
            switch reason.code {
            case Reason.cheatsUnreadable.code: "Play Without Cheats?"
            case Reason.amiiboUnreadable.code: "Play Without amiibo?"
            default: "Play Here Anyway?"
            }
        }
    }

    func message(holder: LaunchPrompts.Holder) -> LocalizedStringResource {
        switch self {
        case .save(let question, let kind): question.message(holder: holder, about: kind)
        case .warning(let reason) where reason.code != Reason.playingElsewhere.code: reason.message
        case .warning(let reason): "\(reason.message) Both devices’ progress is kept, and you choose which to continue next time."
        }
    }
}

private extension Reason {
    /// What the player presses to launch despite this.
    var goOnLabel: LocalizedStringResource {
        code == Reason.playingElsewhere.code ? "Play Here" : "Play"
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
