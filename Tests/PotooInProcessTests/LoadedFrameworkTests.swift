#if canImport(Darwin)
import Foundation
import Testing
@testable import PotooInProcess

@Suite struct LoadedFrameworkTests {
    @Test func aRefusalIsSaidOnceAndWithoutTheLongPaths() {
        let path = "/var/mobile/Containers/Data/Application/1/Game.framework/Game"
        let refused = "(code signature invalid in <00> '/private\(path)' (errno=1) sliceOffset=0x00000000)"
        let failure = "dlopen(\(path), 0x0006): tried: '\(path)' \(refused), '/private/preboot/Cryptexes/OS\(path)' (no such file), '\(path)' \(refused)"
        #expect(LoadedFramework.short(failure, without: URL(fileURLWithPath: path)) == "dlopen(Game, 0x0006): tried: 'Game' (code signature invalid in <00> 'Game' (errno=1) sliceOffset=0x00000000)")
        #expect(LoadedFramework.short("dlopen: no memory", without: URL(fileURLWithPath: path)) == "dlopen: no memory")
    }
}
#endif
