import Foundation
import PotooInterface
import Testing

@testable import PotooInstall

struct PreparationBoardTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let title: TitleID = "0100f00d00010000"
    let chunk: Digest = "sha256:a1"

    func downloading(_ board: PreparationBoard) {
        board.begin(title, for: "request")
        board.startDownload(of: title, for: "request", DownloadProgress(reusedLocally: 0, chunks: [chunk: TransferProgress(toDownload: 1_000)], startedAt: start), at: start)
    }

    @Test func movingWithinAStepIsProgressAndNotAChangeOfState() async {
        let board = PreparationBoard()
        let changes = board.changes()
        let progress = board.progress()
        downloading(board)
        for bytes in [Int64(100), 200, 200, 1_000] {
            board.moved(chunk, TransferProgress(downloaded: bytes, toDownload: 1_000), at: start)
        }
        board.show(.placing, of: title, for: "request")
        board.end(title, for: "request")
        board.finish()
        #expect(await changes.reduce(into: 0) { count, _ in count += 1 } == 4)
        let shown = await progress.reduce(into: [InstallState.Preparation]()) { $0.append($1.preparation) }
        let bytes = shown.compactMap { if case .downloading(let transfer) = $0 { transfer.downloaded } else { nil } }
        #expect(shown.first == .building(nil) && shown.last == .placing)
        #expect(bytes == [0, 100, 200, 1_000])
    }

    @Test func aReportThatComesAfterTheDownloadEndedChangesNothing() {
        let board = PreparationBoard()
        downloading(board)
        board.show(.placing, of: title, for: "request")
        board.moved(chunk, TransferProgress(downloaded: 1_000, toDownload: 1_000), at: start)
        board.refreshRate(of: title, for: "request", at: start)
        #expect(board[title] == .placing)
    }

    @Test func onlyTheRequestThatOwnsAPreparationMovesOrEndsIt() {
        let board = PreparationBoard()
        board.begin(title, for: "newer")
        board.show(.placing, of: title, for: "older")
        board.end(title, for: "older")
        board.fail(title, .offline)
        board.dropFailure(of: title)
        #expect(board[title] == .building(nil))
        board.end(title, for: "newer")
        board.fail(title, .offline)
        #expect(board[title] == .failed(.offline))
    }
}
