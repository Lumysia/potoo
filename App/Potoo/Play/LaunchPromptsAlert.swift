import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    private static func leftOut(_ names: [String]) -> ChoiceList {
        let names = names.map { "“\($0)”" }.formatted(.list(type: .and))
        return ChoiceList(id: "mods-left-out", title: Text("Playing Without a Mod"), message: Text("\(names) didn’t start, so the game is running without it. If an update is waiting for this game, update it and play again."), choices: [], startsOnCancel: true, cancelTitle: Text("OK"))
    }

    func launchFeedback(_ play: PlayModel, inFront: Bool) -> some View {
        modifier(LaunchPromptsAsker(prompts: play.prompts, inFront: inFront))
            .failureAlert(Binding(get: { inFront ? play.failure : nil }, set: { play.failure = $0 }))
            .question(inFront ? play.modsLeftOut.map { Self.leftOut($0) } : nil, style: .alert) { play.modsLeftOut = nil }
    }
}

private struct LaunchPromptsAsker: ViewModifier {
    let prompts: LaunchPrompts
    let inFront: Bool
    @Environment(AppModel.self) private var app: AppModel?

    func body(content: Content) -> some View {
        content.question(inFront ? prompts.current?.question(prompts, in: (app?.saveSync?.choice).placeName) : nil, style: .alert) { prompts.dismiss() }
    }
}

private struct SaveButton {
    var choice: SaveChoice
    var label: LocalizedStringResource
}

private extension LaunchPrompts.Prompt {
    func question(_ prompts: LaunchPrompts, in place: String) -> ChoiceList {
        switch self {
        case .save(let question, _):
            let choices = question.buttons(in: place).enumerated().map { index, button in
                Choice(id: String(describing: button.choice), title: Text(button.label), isDefault: question.prefersFirstButton && index == 0) { prompts.choose(button.choice) }
            }
            let cancel: Text = switch question.cancelStyle {
            case .wait: Text("Wait")
            case .cancel: Text("Cancel")
            case .notNow: Text("Not Now")
            }
            return ChoiceList(id: "launch-save", title: Text(title(in: place)), message: Text(message(holder: prompts.holder, in: place)), choices: choices, startsOnCancel: !question.prefersFirstButton, cancelTitle: cancel)
        case .warning(let reason):
            let goOn = Choice(id: "go-on", title: Text(reason.goOnLabel)) { prompts.decide(true) }
            return ChoiceList(id: "launch-warning", title: Text(title(in: place)), message: Text(message(holder: prompts.holder, in: place)), choices: [goOn], startsOnCancel: true)
        }
    }

    func title(in place: String) -> LocalizedStringResource {
        switch self {
        case .save(let question, _): question.title(in: place)
        case .warning(let reason):
            switch reason.code {
            case Reason.cheatsUnreadable.code: "Play Without Cheats?"
            case Reason.amiiboUnreadable.code: "Play Without amiibo?"
            case Reason.saveHeldByMod.code: "Keep This Device’s Save?"
            default: "Play Here Anyway?"
            }
        }
    }

    func message(holder: LaunchPrompts.Holder, in place: String) -> LocalizedStringResource {
        switch self {
        case .save(let question, let kind): question.message(holder: holder, in: place, about: kind)
        case .warning(let reason) where reason.code != Reason.playingElsewhere.code: reason.message
        case .warning(let reason): "\(reason.message) Both devices’ progress is kept, and you choose which to continue next time."
        }
    }
}

private extension Reason {
    var goOnLabel: LocalizedStringResource {
        code == Reason.playingElsewhere.code ? "Play Here" : "Play"
    }
}

private extension SaveQuestion {
    func buttons(in place: String) -> [SaveButton] {
        if case .cloudUnavailable(_, .some) = self { return [SaveButton(choice: .offline, label: "Play with This Device’s Save")] }
        guard !offers.isEmpty else { return [SaveButton(choice: .offline, label: "Start a New Game")] }
        return offers.map { offer in SaveButton(choice: offer.choice, label: Self.label(offer.choice, isOlder: offer.isOlder || isBehind, in: place)) }
    }

    private static func label(_ choice: SaveChoice, isOlder: Bool, in place: String) -> LocalizedStringResource {
        switch (choice, isOlder) {
        case (.cloud, false): "Use the Save in \(place)"
        case (.cloud, true): "Use the Older Save in \(place)"
        case (_, false): "Use This Device’s Save"
        case (_, true): "Use This Device’s Older Save"
        }
    }

    private var isBehind: Bool {
        if case .cloudBehind = self { true } else { false }
    }

    enum CancelStyle { case wait, cancel, notNow }

    var cancelStyle: CancelStyle {
        switch self {
        case .cloudBehind, .cloudUnknown, .cloudDamaged: .wait
        case .cloudUnavailable: .cancel
        case .fork: missing.isEmpty ? .notNow : .wait
        }
    }

    var prefersFirstButton: Bool {
        if case .cloudUnavailable = self { true } else { false }
    }
}
