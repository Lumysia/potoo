import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.Device
import struct BurrowCore.DeviceRequest
import struct BurrowCore.LinkCode
import protocol BurrowCore.Linking

@Observable
public final class DevicesModel {
    public enum Adding: Hashable, Sendable {
        case compare([String], confirmed: Bool)
        case waiting
        case added(String)
    }

    public let burrow: Burrow
    public private(set) var requests: [DeviceRequest] = []
    /// The people who build for this device; exported build folders are a way to install, not a host.
    public private(set) var hosts: [BuildHost] = []
    /// This Mac's own build host, where the owner answers people who ask to use it.
    public let thisMac: ThisMacHostModel?
    public private(set) var adding: Adding?
    public var failure: BurrowError?

    private let services: AppServices
    private var linking: (any Linking)?
    public var isLinking: Bool { linking != nil }

    public init(burrow: Burrow, services: AppServices) {
        self.burrow = burrow
        self.services = services
        thisMac = services.thisMac.map { ThisMacHostModel(host: $0) }
    }

    public var devices: [Device] { burrow.identity.devices.all }
    public var isMainDevice: Bool { burrow.identity.devices.thisDevice?.isKeeper == true }
    public var mainDevice: Device? { burrow.identity.devices.keeper }
    /// Only the main device removes devices and hands the role over, and never for itself.
    public func canManage(_ device: Device) -> Bool { isMainDevice && !device.isThisDevice }
    public static let limit = 12

    public func follow() async {
        await reloadHosts()
        await withTaskGroup { group in
            group.addTask {
                for await event in self.burrow.events() {
                    if case .deviceRequested(let request) = event { await self.received(request) }
                }
            }
            group.addTask {
                for await _ in self.services.buildClient.changes() { await self.reloadHosts() }
            }
            group.addTask { await self.thisMac?.follow() }
        }
    }

    /// Starts adding the device that shows this link, scanned from its code or pasted.
    public func add(link payload: String) async {
        guard let code = LinkPayload.code(from: payload.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            failure = .invalid
            return
        }
        let linking = burrow.identity.addDevice(scanned: code)
        self.linking = linking
        do {
            for try await step in linking.steps {
                switch step {
                case .compare(let words): adding = .compare(words, confirmed: false)
                case .showCode, .waitingForKeeper: adding = .waiting
                case .linked(let device): adding = .added(device.name)
                case .ready, .catchingUp: break
                }
            }
        } catch let error as BurrowError {
            failure = error
            adding = nil
        } catch {
            failure = .invalid
            adding = nil
        }
        self.linking = nil
    }

    public func confirmWords(match: Bool) async {
        if match, case .compare(let words, _) = adding { adding = .compare(words, confirmed: true) }
        await linking?.confirm(wordsMatch: match)
        if !match { await cancelAdding() }
    }

    public func cancelAdding() async {
        await linking?.cancel()
        linking = nil
        adding = nil
    }

    public func finishAdding() {
        adding = nil
    }

    public func approve(_ request: DeviceRequest) async {
        await run { () async throws(BurrowError) in try await self.burrow.identity.approve(request) }
        requests.removeAll { $0.id == request.id }
    }

    public func deny(_ request: DeviceRequest) async {
        await burrow.identity.deny(request)
        requests.removeAll { $0.id == request.id }
    }

    public func remove(_ device: Device) async {
        await run { () async throws(BurrowError) in try await self.burrow.identity.removeDevice(device.id) }
    }

    public func makeMain(_ device: Device) async {
        await run { () async throws(BurrowError) in try await self.burrow.identity.handOverKeeper(to: device.id) }
    }

    private func received(_ request: DeviceRequest) {
        if !requests.contains(where: { $0.id == request.id }) { requests.append(request) }
    }

    public func rename(_ device: Device, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != device.name else { return }
        await run { () async throws(BurrowError) in try await self.burrow.identity.renameDevice(device.id, to: name, color: device.color) }
    }

    private func reloadHosts() async {
        hosts = await services.buildClient.hosts().filter { $0.origin == .person }
    }

    private func run(function: String = #function, _ action: () async throws(BurrowError) -> Void) async {
        if case .failure(let error) = await outcome(function: function, action) { failure = error }
    }
}

public enum LinkPayload {
    public static let prefix = "potoo-link:"

    public static func text(qr: Data, shortCode: String) -> String {
        prefix + shortCode + ":" + qr.base64EncodedString()
    }

    public static func code(from text: String) -> LinkCode? {
        guard text.hasPrefix(prefix) else { return nil }
        let parts = text.dropFirst(prefix.count).split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let bytes = Data(base64Encoded: String(parts[1])) else { return nil }
        return LinkCode(bytes: bytes, shortCode: String(parts[0]))
    }
}
