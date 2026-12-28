import Foundation
@testable import PotooBuildHost
import Testing

struct OpenFilesTests {
    @Test(arguments: [(256, 1 << 62, 10240), (256, 4096, 4096), (20000, 1 << 62, nil), (4096, 4096, nil)] as [(rlim_t, rlim_t, rlim_t?)])
    func aLowLimitIsRaisedAndAHighOneKept(now: rlim_t, most: rlim_t, expected: rlim_t?) {
        let raised = OpenFiles.raised(rlimit(rlim_cur: now, rlim_max: most))
        #expect(raised?.rlim_cur == expected)
        #expect(raised == nil || raised?.rlim_max == most)
    }
}
