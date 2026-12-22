import BurrowCore
@testable import PotooBuildClient
import Testing

struct TransferMeterTests {
    @Test func onlyBytesFromSourcesWhileItRanCount() {
        let start = ContinuousClock.now
        var meter = TransferMeter()
        func see(_ downloaded: UInt64, _ state: FileProgress.State, second: Int) {
            meter.saw(FileProgress(total: 1000, reusedLocally: 0, downloaded: downloaded, state: state), at: start + .seconds(second))
        }
        see(0, .waitingForSource, second: 0)
        see(200, .running(sources: 1), second: 10)
        see(300, .running(sources: 1), second: 12)
        see(300, .waitingForDirectPath, second: 13)
        see(300, .running(sources: 1), second: 73)
        see(400, .paused, second: 74)
        see(900, .running(sources: 1), second: 100)
        see(1000, .done, second: 101)
        #expect(meter.resumed == 200)
        #expect(meter.fetched == 300)
        #expect(meter.running == .seconds(5))
    }
}
