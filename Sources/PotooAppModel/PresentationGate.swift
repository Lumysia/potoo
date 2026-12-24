import Foundation

public struct PresentationGate: Equatable, Sendable {
    private var isLeaving = false

    public init() {}

    public func shown<Item>(_ wanted: Item?) -> Item? {
        isLeaving ? nil : wanted
    }

    public func shown(_ wanted: Bool) -> Bool {
        !isLeaving && wanted
    }

    public func takesSystemClose() -> Bool {
        !isLeaving
    }

    public mutating func leaves<ID: Equatable>(_ page: ID, asked wanted: ID?) -> Bool {
        isLeaving = true
        return wanted == page
    }

    public mutating func left() {
        isLeaving = false
    }
}
