import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

public struct DeviceEntry: Identifiable, Hashable, Sendable {
    public var device: Device
    public var details: DeviceDetails?

    public var id: Device.ID { device.id }
}

@Observable
public final class DevicesModel: BurrowActing, Identifiable {
    public enum Adding: Hashable, Sendable {
        case compare([String], confirmed: Bool)
        case waiting
        case added(String)
    }

    public let burrow: Burrow
    public private(set) var requests: [DeviceRequest] = []
    public private(set) var details: [Device.ID: DeviceDetails] = [:]
    public private(set) var adding: Adding?
    public var failure: BurrowError?
    public var refusal: Reason?

    private let owner: any OwnerCheck
    private var linking: (any Linking)?
    public var isLinking: Bool { linking != nil }

    public init(burrow: Burrow, owner: any OwnerCheck) {
        self.burrow = burrow
        self.owner = owner
    }

    public var devices: [Device] { burrow.identity.devices.all }

    public var entries: [DeviceEntry] {
        devices
            .sorted { lhs, rhs in
                if lhs.isThisDevice != rhs.isThisDevice { return lhs.isThisDevice }
                if lhs.isKeeper != rhs.isKeeper { return lhs.isKeeper }
                let (seenLeft, seenRight) = (Self.seen(lhs), Self.seen(rhs))
                return seenLeft != seenRight ? seenLeft > seenRight : lhs.name < rhs.name
            }
            .map { DeviceEntry(device: $0, details: details[$0.id]) }
    }

    private static func seen(_ device: Device) -> Date {
        switch device.presence {
        case .online: .distantFuture
        case .offline(let seen): seen ?? .distantPast
        }
    }

    public var isMainDevice: Bool { burrow.identity.devices.thisDevice?.isKeeper == true }
    public var mainDevice: Device? { burrow.identity.devices.keeper }
    public func canManage(_ device: Device) -> Bool { isMainDevice && !device.isThisDevice }
    public static let limit = 12

    public func follow() async {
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
        }
    }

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

    public func confirmWords(match: Bool, for purpose: String) async {
        let linking = linking
        if match { guard await isOwner(for: purpose) else { return } }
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

    public func approve(_ request: DeviceRequest, for purpose: String) async {
        guard await isOwner(for: purpose) else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.identity.approve(request) }
        requests.removeAll { $0.id == request.id }
    }

    public func deny(_ request: DeviceRequest) async {
        await burrow.identity.deny(request)
        requests.removeAll { $0.id == request.id }
    }

    public func remove(_ device: Device, for purpose: String) async {
        guard await isOwner(for: purpose) else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.identity.removeDevice(device.id) }
    }

    public func makeMain(_ device: Device, for purpose: String) async {
        guard await isOwner(for: purpose) else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.identity.handOverKeeper(to: device.id) }
    }

    private func isOwner(for purpose: String) async -> Bool {
        guard isMainDevice else { return true }
        return await owner.passes(for: purpose) { refusal = $0 }
    }

    private func take(details: [Device.ID: DeviceDetails]) {
        self.details = details
    }

    private func received(_ request: DeviceRequest) {
        if !requests.contains(where: { $0.id == request.id }) { requests.append(request) }
    }

    public func setRing(_ color: String, of device: Device) async {
        guard color != device.color else { return }
        let wearer = devices.first { $0.id != device.id && $0.color == color }
        let spare = DeviceRing.colors.first { free in !devices.contains { $0.color == free } }
        var rings: [(Device, String)] = []
        if let wearer, let aside = spare ?? device.color { rings.append((wearer, aside)) }
        rings.append((device, color))
        if let wearer, spare != nil, let old = device.color { rings.append((wearer, old)) }
        for (device, color) in rings {
            guard await perform({ () async throws(BurrowError) in try await self.burrow.identity.renameDevice(device.id, to: device.name, color: color) }) != nil else { return }
        }
    }

    public func rename(_ device: Device, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != device.name else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.identity.renameDevice(device.id, to: name, color: device.color) }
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
