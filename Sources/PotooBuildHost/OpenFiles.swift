import Foundation

public enum OpenFiles {
    static let wanted: rlim_t = 10240
    #if canImport(Glibc)
    private static let openFiles = __rlimit_resource_t(RLIMIT_NOFILE.rawValue)
    #else
    private static let openFiles = RLIMIT_NOFILE
    #endif

    public static func allowEnough() {
        var limit = rlimit()
        guard getrlimit(openFiles, &limit) == 0, var enough = raised(limit) else { return }
        setrlimit(openFiles, &enough)
    }

    static func raised(_ limit: rlimit) -> rlimit? {
        let most = min(wanted, limit.rlim_max)
        return limit.rlim_cur < most ? rlimit(rlim_cur: most, rlim_max: limit.rlim_max) : nil
    }
}
