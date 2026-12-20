import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.Device
import struct BurrowCore.PerDeviceRecords
import PotooBurrow
import struct BurrowCore.DeviceRequest
import struct BurrowCore.LinkCode
import protocol BurrowCore.Linking

/// One of the person's devices as the list shows it: Burrow's name, ring colour and last seen,
/// with what the device itself said about its kind and system.
public struct DeviceEntry: Identifiable, Hashable, Sendable {
    public var device: Device
    public var details: DeviceDetails?

    public var id: Device.ID { device.id }
}

/// A build host as the list shows it: what the app hears from it, and whether it is the host
/// running on this Mac.
public struct HostEntry: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case working(running: Int, waiting: Int)
        case ready
        /// This Mac's own host is on, but no status from it has arrived yet.
        case connecting
        case offline
    }

    public var host: BuildHost
    public var state: State
    public var isThisMac: Bool

    public var id: PersonID { host.id }

    /// `thisMac` is the state of the host this Mac runs, when it can run one: the row of that host
    /// never says offline while it is on, since the app only waits for its first word.
    public init(host: BuildHost, thisMac: ThisMacHostState?) {
        self.host = host
        var isThisMac = false
        var isOn = false
        switch thisMac {
        case .on(let card):
            isOn = true
            isThisMac = card?.person == host.id.rawValue
        case .needsApproval, .off, nil:
            break
        }
        self.isThisMac = isThisMac
        if let status = host.status {
            state = status.jobs.isEmpty && status.queued == 0 ? .ready : .working(running: status.jobs.count, waiting: status.queued)
        } else {
            state = isThisMac && isOn ? .connecting : .offline
        }
    }
}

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
    public private(set) var details: [Device.ID: DeviceDetails] = [:]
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

    /// This device first, then the main device, then the others by when they were last seen.
    public var entries: [DeviceEntry] {
        devices
            .sorted { lhs, rhs in
                if lhs.isThisDevice != rhs.isThisDevice { return lhs.isThisDevice }
                if lhs.isKeeper != rhs.isKeeper { return lhs.isKeeper }
                let (seenLeft, seenRight) = (lhs.lastSeen ?? .distantPast, rhs.lastSeen ?? .distantPast)
                return seenLeft != seenRight ? seenLeft > seenRight : lhs.name < rhs.name
            }
            .map { DeviceEntry(device: $0, details: details[$0.id]) }
    }

    public var hostEntries: [HostEntry] {
        let local = thisMac?.state
        return hosts.map { HostEntry(host: $0, thisMac: local) }
    }

    public var isMainDevice: Bool { burrow.identity.devices.thisDevice?.isKeeper == true }
    public var mainDevice: Device? { burrow.identity.devices.keeper }
    /// Only the main device removes devices and hands the role over, and never for itself.
    public func canManage(_ device: Device) -> Bool { isMainDevice && !device.isThisDevice }
    public static let limit = 12

    public func follow() async {
        await reloadHosts()
        let kind = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
        details = (try? await burrow.data.values(in: kind)) ?? [:]
        await withTaskGroup { group in
            group.addTask {
                for await values in self.burrow.data.changes(in: kind) { await self.take(details: values) }
            }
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

    private func take(details: [Device.ID: DeviceDetails]) {
        self.details = details
    }

    private func received(_ request: DeviceRequest) {
        if !requests.contains(where: { $0.id == request.id }) { requests.append(request) }
    }

    /// Gives the device a ring colour; the ring is how it looks in rooms and games.
    public func setRing(_ color: String, of device: Device) async {
        guard color != device.color else { return }
        await run { () async throws(BurrowError) in try await self.burrow.identity.renameDevice(device.id, to: device.name, color: color) }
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
