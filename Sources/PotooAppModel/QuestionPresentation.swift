import Foundation

/// Where a question is asked: in the system's dialog, or in a controller's menu panel, which a
/// controller can answer. It moves to the panel as soon as a controller is in use, and once
/// there it stays until it is answered, so a click on the panel answers the question rather than
/// taking it away.
public struct QuestionPresentation<ID: Hashable & Sendable>: Equatable, Sendable {
    private var inPanel: ID?

    public init() {}

    public func usesPanel(for question: ID?, controllerInUse: Bool) -> Bool {
        guard let question else { return false }
        return controllerInUse || inPanel == question
    }

    public mutating func update(question: ID?, controllerInUse: Bool) {
        inPanel = usesPanel(for: question, controllerInUse: controllerInUse) ? question : nil
    }
}
