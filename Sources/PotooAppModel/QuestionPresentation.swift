import Foundation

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
