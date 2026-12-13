#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// CPU time and peak memory of this process's finished children. A host runs one build at a
/// time, so the difference across a build is that build's.
struct ChildUsage {
    var cpuSeconds: Double
    var peakMemory: Int64

    static func now() -> ChildUsage {
        var usage = rusage()
        #if canImport(Darwin)
        getrusage(RUSAGE_CHILDREN, &usage)
        let memoryUnit: Int64 = 1
        #else
        getrusage(RUSAGE_CHILDREN.rawValue, &usage)
        let memoryUnit: Int64 = 1024
        #endif
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return ChildUsage(cpuSeconds: user + system, peakMemory: Int64(usage.ru_maxrss) * memoryUnit)
    }
}
