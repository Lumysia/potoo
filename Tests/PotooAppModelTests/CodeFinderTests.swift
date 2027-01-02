import BurrowCore
import BurrowFake
@testable import PotooAppModel
import PotooTestSupport
import Testing

@MainActor @Suite(.timeLimit(.minutes(1)))
struct CodeFinderTests {
    private final class Lookups {
        var asked: [String] = []
        var waiting: [CheckedContinuation<Result<String, BurrowError>, Never>] = []
        var failures: [BurrowError] = []

        func finder() -> CodeFinder<String> {
            CodeFinder { code in
                self.asked.append(code)
                return await withCheckedContinuation { self.waiting.append($0) }
            } fail: { self.failures.append($0) }
        }
    }

    private func codes() async throws -> (String, String) {
        (try await FakeBurrow(.fresh("Ines")).burrow.friends.friendCode().description, try await FakeBurrow(.fresh("Mira")).burrow.friends.friendCode().description)
    }

    @Test func theSameCodeReadAgainNeitherAsksTwiceNorLosesWhoWasFound() async throws {
        let lookups = Lookups(), finder = lookups.finder()
        let (ines, _) = try await codes()
        let first = Task { await finder.find(ines) }
        try await eventually { lookups.waiting.count == 1 }
        #expect(finder.isLooking)
        let second = Task { await finder.find(ines) }
        try await Task.sleep(for: .milliseconds(50))
        lookups.waiting[0].resume(returning: .success("Ines"))
        await first.value
        await second.value
        await finder.find(ines)
        #expect(lookups.asked == [ines])
        #expect(finder.found == "Ines" && !finder.isLooking && lookups.failures.isEmpty)
    }

    @Test func anotherCodeReplacesTheLookupUnderWayAndOnlyItsFailureIsTold() async throws {
        let lookups = Lookups(), finder = lookups.finder()
        let (ines, mira) = try await codes()
        let first = Task { await finder.find(ines) }
        try await eventually { lookups.waiting.count == 1 }
        let second = Task { await finder.find(mira) }
        try await eventually { lookups.waiting.count == 2 }
        lookups.waiting[0].resume(returning: .failure(.unreachable))
        await first.value
        #expect(lookups.failures.isEmpty && finder.isLooking)
        lookups.waiting[1].resume(returning: .failure(.notFound))
        await second.value
        #expect(lookups.failures == [.notFound] && finder.found == nil && !finder.isLooking)

        let again = Task { await finder.find(mira) }
        try await eventually { lookups.waiting.count == 3 }
        lookups.waiting[2].resume(returning: .success("Mira"))
        await again.value
        #expect(finder.found == "Mira")
    }
}

extension CodeFinder {
    func found(by code: String) async -> Found? {
        await find(code)
        return found
    }
}
