@testable import EngineStandIns
import Foundation
import PotooICloud
import PotooInterface
@testable import PotooKeeping
@testable import PotooNxnative
import PotooSaveSync

extension NxnativeStandIn {
    static func runtime(at root: URL, starter: (any GameStarter)? = nil, pace: SessionPace = pace, saves: any SaveCalls) -> NxnativeRuntime {
        let places = places(in: root)
        let kept = KeptStarter(keeper: KeptHere(NxnativeGames(), saves: KeptSaves(places: places, calls: saves)))
        return NxnativeRuntime(saves: KeptSaves(places: places, calls: saves), starter: starter ?? kept, pace: pace, history: HistoryWriter(ICloudFiles()))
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
