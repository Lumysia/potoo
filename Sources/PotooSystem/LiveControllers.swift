import Foundation
import PotooInterface
#if canImport(GameController)
import GameController
#endif

public struct LiveControllers: GameControllers {
    public init() {}

    public func connected() async -> [ControllerInfo] {
        #if canImport(GameController)
        await MainActor.run { GCController.controllers().map(Self.info) }
        #else
        []
        #endif
    }

    public func changes() -> AsyncStream<[ControllerInfo]> {
        #if canImport(GameController)
        AsyncStream { continuation in
            let center = NotificationCenter.default
            let update: @Sendable (Notification) -> Void = { _ in
                Task { @MainActor in continuation.yield(GCController.controllers().map(Self.info)) }
            }
            let connect = center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: nil, using: update)
            let disconnect = center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: nil, using: update)
            nonisolated(unsafe) let tokens = [connect, disconnect]
            continuation.onTermination = { _ in tokens.forEach(center.removeObserver) }
        }
        #else
        AsyncStream { $0.finish() }
        #endif
    }

    #if canImport(GameController)
    @MainActor
    private static func info(_ controller: GCController) -> ControllerInfo {
        ControllerInfo(
            id: String(describing: ObjectIdentifier(controller)),
            name: controller.vendorName ?? controller.productCategory,
            buttons: controller.physicalInputProfile.buttons.keys.sorted()
        )
    }
    #endif
}
