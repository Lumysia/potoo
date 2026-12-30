import PotooInterface
import Testing
@testable import PotooSystem

struct LocalNetworkSignsTests {
    private func steps(_ signs: [LocalNetworkSigns.Sign], isAsking: Bool = true, questionsComeInFront: Bool = true) -> [LocalNetworkSigns.Step] {
        var seen = LocalNetworkSigns(isAsking: isAsking, questionsComeInFront: questionsComeInFront)
        return signs.map { seen.take($0) }
    }

    @Test func aRefusalWhileTheQuestionIsOnScreenIsNoAnswer() {
        #expect(steps([.refused, .left, .waited, .cameBack]) == [.wait(LocalNetworkSigns.patience), .wait(nil), .goOn, .lookAgain])
        #expect(steps([.left, .refused, .cameBack]) == [.wait(nil), .goOn, .lookAgain])
    }

    @Test func aRefusalWithoutAQuestionIsAnOldNo() {
        #expect(steps([.refused], isAsking: false) == [.answer(.denied)])
        #expect(steps([.refused, .waited]).last == .answer(.denied))
    }

    @Test func aMacWaitsLongerSinceItsQuestionLeavesPotooInFront() {
        #expect(steps([.refused, .refused, .waited], questionsComeInFront: false) == [.wait(LocalNetworkSigns.timeToAnswer), .goOn, .answer(.unknown)])
        #expect(steps([.refused, .began], questionsComeInFront: false).last == .answer(.allowed))
    }

    @Test func onlyWhatWasFoundIsProof() {
        #expect(steps([.began, .found], isAsking: false) == [.goOn, .answer(.allowed)])
        #expect(steps([.began, .waited], isAsking: false) == [.goOn, .answer(.unknown)])
    }
}
