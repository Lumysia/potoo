import Foundation
@testable import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SaveSyncModelTests {
    static let folder = URL(fileURLWithPath: "/picked/Game Saves", isDirectory: true)

    @Test func lookingChoosesNothing() async throws {
        let sync = FakeSaveSync(SaveSyncState(choice: nil, offersICloud: false)), model = SaveSyncModel(sync: sync)
        #expect(!model.isNotSetUp)
        #expect(!model.needsPerson)
        await model.reload()
        #expect(model.isNotSetUp)
        #expect(model.needsPerson)
        #expect(await sync.chosen.isEmpty)
    }

    @Test(arguments: [
        (nil, false),
        (Reason.saveICloudMissing, true),
        (Reason.saveFolderMissing, true),
        (Reason.cloudUnavailable.with(["step": "account"]), true),
        (Reason.cloudUnavailable.with(["step": "container"]), true),
        (Reason.cloudUnavailable, false),
        (Reason.cloudUnavailable.with(["step": "read"]), false),
        (Reason.saveFolderDisconnected.with(["volume": "Stick"]), false),
    ] as [(Reason?, Bool)])
    func onlyATroubleThatStaysNeedsThePerson(trouble: Reason?, needsPerson: Bool) async throws {
        let model = SaveSyncModel(sync: FakeSaveSync(SaveSyncState(choice: .iCloud, trouble: trouble, offersICloud: true)))
        await model.reload()
        #expect(model.trouble == trouble)
        #expect(model.needsPerson == needsPerson)
    }

    @Test func choosingGoesOnWhenThePageCloses() async throws {
        let sync = FakeSaveSync(), model = SaveSyncModel(sync: sync)
        await sync.hold(true)
        let page = Task { await model.choose(.folder(Self.folder)) }
        while await sync.chosen.isEmpty { await Task.yield() }
        #expect(model.isWorking)
        await model.choose(.thisDevice)
        page.cancel()
        await sync.hold(false)
        await page.value
        #expect(!model.isWorking)
        #expect(model.failure == nil)
        #expect(model.choice == .folder("Game Saves"))
        #expect(await sync.chosen == [.folder(Self.folder)])
    }

    @Test func aRefusalKeepsTheChoiceAndSaysWhy() async throws {
        let sync = FakeSaveSync(), model = SaveSyncModel(sync: sync)
        await sync.refuse(with: .saveFolderUnfit)
        await model.choose(.folder(Self.folder))
        #expect(model.failure == .saveFolderUnfit)
        #expect(model.choice == .iCloud)
    }

    @Test func theAppLooksAtItOnItsOwn() async throws {
        let device = try await FakeScenario.standard().device
        let app = AppModel(services: TestWorld.services(on: device, saveSync: FakeSaveSync(SaveSyncState(choice: .folder("Game Saves"), offersICloud: false))))
        let model = try #require(app.saveSync)
        while model.state == nil { await Task.yield() }
        #expect(model.choice == .folder("Game Saves"))
        #expect(AppModel(services: TestWorld.services(on: device, saveSync: nil)).saveSync == nil)
    }
}
