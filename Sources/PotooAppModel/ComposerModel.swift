import BurrowCore
import Foundation
import Observation

@MainActor
@Observable
public final class ComposerModel {
    public struct Outgoing: Equatable, Sendable {
        public let text: String
        public let mode: ComposerMode
    }

    public var mode = ComposerMode.message {
        didSet {
            guard case .edit(let message) = mode, oldValue.editTarget != message.id else { return }
            edited = if case .text(let text) = message.content { text } else { "" }
        }
    }
    private var draft = ""
    private var edited = ""

    public init() {}

    public var text: String {
        get { mode.editTarget == nil ? draft : edited }
        set { if mode.editTarget == nil { draft = newValue } else { edited = newValue } }
    }

    public func take() -> Outgoing {
        let outgoing = Outgoing(text: text, mode: mode)
        text = ""
        mode = .message
        return outgoing
    }

    public func putBack(_ outgoing: Outgoing) {
        if case .edit = outgoing.mode {
            guard mode.editTarget == nil else { return }
            mode = outgoing.mode
            edited = outgoing.text
        } else {
            draft = [outgoing.text, draft].filter { !$0.isEmpty }.joined(separator: "\n")
            if mode == .message { mode = outgoing.mode }
        }
    }
}
