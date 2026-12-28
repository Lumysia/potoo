@testable import EngineStandIns
import Foundation
import PotooInterface
@testable import PotooNxnative

extension NxnativeStandIn {
    static func runtime(at root: URL, starter: any GameStarter = ChildProcessStarter(), saves: (any SaveCalls)? = nil) -> NxnativeRuntime {
        NxnativeRuntime(places: places(in: root), signer: .plain, starter: starter, heartbeat: .milliseconds(50), saves: saves)
    }

    func engine(names name: LaunchEnvironment.Switch) throws {
        try Data("engine \(name.rawValue)\0".utf8).write(to: GameLayout(folder: build.folder).code)
    }

    func play(_ steps: String) async throws -> (SessionID, [EngineEvent]) {
        let plan = try plan(steps)
        return (plan.id, try await play(plan, on: runtime))
    }

    func keep(_ kinds: Set<SaveKind>) throws {
        try Self.control(kinds).write(to: GameLayout(folder: build.folder).control)
    }

    func launchEnvironment(_ session: SessionID) throws -> String {
        try String(contentsOf: root.appendingPathComponent("engine/sessions/\(session.rawValue)/launch.env"), encoding: .utf8)
    }
}
