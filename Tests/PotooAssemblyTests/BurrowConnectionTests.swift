import BurrowCore
import BurrowFake
import Foundation
@testable import PotooAssembly
import Synchronization
import Testing

struct BurrowConnectionTests {
    final class Connected: Sendable {
        let people = Mutex<[PersonID]>([])

        func connect(_ burrow: Burrow) async throws(BurrowError) {
            people.withLock { $0.append(burrow.identity.me) }
        }

        var count: Int { people.withLock { $0.count } }
    }

    @Test func aReadyBurrowIsConnectedBeforeTheAppGetsIt() async throws {
        let connected = Connected()
        guard case .ready(let burrow) = try await BurrowConnection.connecting(FakeBurrow.open(), with: connected.connect) else { Issue.record("not ready"); return }
        #expect(connected.people.withLock { $0 } == [burrow.identity.me])
    }

    @Test func anIdentityCreatedLaterIsConnectedOnce() async throws {
        let connected = Connected()
        guard case .needsSetup(let setup) = try await BurrowConnection.connecting(FakeBurrow.open(needsSetup: true), with: connected.connect) else { Issue.record("no setup"); return }
        #expect(connected.count == 0)
        let identity = try await setup.create(Profile(name: "Ana"), deviceName: "Ana's Mac")
        #expect(connected.people.withLock { $0 } == [identity.burrow.identity.me])
    }

    @Test func aLinkedDeviceIsConnectedBeforeItsReadyStep() async throws {
        let connected = Connected()
        guard case .needsSetup(let setup) = try await BurrowConnection.connecting(FakeBurrow.open(needsSetup: true), with: connected.connect) else { Issue.record("no setup"); return }
        let linking = setup.link(deviceName: "Ana's iPad")
        for try await step in linking.steps {
            switch step {
            case .showCode: await linking.confirm(wordsMatch: true)
            case .ready(let burrow): #expect(connected.people.withLock { $0 } == [burrow.identity.me])
            default: continue
            }
        }
        #expect(connected.count == 1)
    }
}
