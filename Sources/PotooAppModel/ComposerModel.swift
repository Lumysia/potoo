import BurrowCore
import Foundation
import Observation

/// The words in a chat's bar. The message being written and the change to a sent one are kept
/// apart, so starting, dropping or failing an edit never touches the message being written.
@MainActor
@Observable
public final class ComposerModel {
    /// What left the bar on its way out, to put back when it couldn't go.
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

    /// What the field shows: the change under way while editing, the message being written otherwise.
    public var text: String {
        get { mode.editTarget == nil ? draft : edited }
        set { if mode.editTarget == nil { draft = newValue } else { edited = newValue } }
    }

    /// Hands over what the field holds and goes back to writing a message.
    public func take() -> Outgoing {
        let outgoing = Outgoing(text: text, mode: mode)
        text = ""
        mode = .message
        return outgoing
    }

    /// Brings back what couldn't go. A message comes back before anything written since, and an
    /// edit opens again unless another one is under way.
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
