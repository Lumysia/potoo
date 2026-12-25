import Foundation
import PotooInterface
#if canImport(Metal)
import Metal
#endif
#if canImport(Network)
import Network
#endif

public final class LiveDeviceStatus: DeviceStatus {
    public let device: DeviceInfo

    public init(device: DeviceInfo) {
        self.device = device
    }

    public static func info(deviceClass: DeviceClass, idFile: URL) throws(Reason) -> DeviceInfo {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DeviceInfo(id: try stableID(at: idFile), deviceClass: deviceClass, os: OSVersion(version.majorVersion, version.minorVersion), gpuArchitecture: gpuArchitecture, lacks: lacks)
    }

    public func thermalState() async -> ThermalState {
        Self.current
    }

    public func thermalChanges() -> AsyncStream<ThermalState> {
        #if canImport(Darwin)
        AsyncStream { continuation in
            let observer = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
                continuation.yield(Self.current)
            }
            nonisolated(unsafe) let token = observer
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
        #else
        AsyncStream { $0.finish() }
        #endif
    }

    public func connectivity() -> AsyncStream<Bool> {
        #if canImport(Network)
        AsyncStream { continuation in
            nonisolated(unsafe) let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in continuation.yield(path.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "potoo.connectivity"))
        }
        #else
        AsyncStream { continuation in
            continuation.yield(true)
            continuation.finish()
        }
        #endif
    }

    private static var current: ThermalState {
        #if canImport(Darwin)
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .serious
        }
        #else
        .nominal
        #endif
    }

    private static var gpuArchitecture: String {
        #if canImport(Metal)
        MTLCreateSystemDefaultDevice()?.architecture.name ?? "unknown"
        #else
        "none"
        #endif
    }

    private static var lacks: Set<DeviceFeature> {
        var lacks: Set<DeviceFeature> = []
        #if os(iOS)
        lacks.insert(.jit)
        #endif
        #if canImport(Metal)
        if MTLCreateSystemDefaultDevice()?.supportsBCTextureCompression == false { lacks.insert(.bcTextures) }
        #endif
        return lacks
    }

    private static func stableID(at file: URL) throws(Reason) -> DeviceRef {
        do {
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty {
                return DeviceRef(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let id = UUID().uuidString.lowercased()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(id.utf8).write(to: file, options: .atomic)
            return DeviceRef(id)
        } catch {
            throw Reason(error)
        }
    }
}
