import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooAppModel

@MainActor
struct SystemFilesModelTests {
    @Test
    func systemDataNeedsKeysAndShowsItsVersion() async {
        let model = SystemFilesModel(files: FakeSystemFiles(version: "22.1.0"))
        await model.importSystemData(from: URL(fileURLWithPath: "/software"))
        #expect(model.failure == .consoleKeysNeeded)
        #expect(model.state == SystemFilesState())

        await model.importKeys(from: URL(fileURLWithPath: "/made-up.keys"))
        await model.importSystemData(from: URL(fileURLWithPath: "/software"))
        #expect(model.failure == nil)
        #expect(model.state == SystemFilesState(hasKeys: true, hasSystemData: true, systemVersion: "22.1.0"))
        #expect(!model.isImporting)
    }
}
