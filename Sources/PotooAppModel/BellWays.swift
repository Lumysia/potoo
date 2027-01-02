import BurrowCore
import Foundation
import Observation
import PotooInterface

/// The ways this device is rung while Potoo is closed, and by whom.
@Observable
public final class BellWays: BurrowActing {
    public static let page = URL(string: "https://potoo-app.github.io/potoo/bell/")!
    public nonisolated static let ntfy = "ntfy.sh"
    /// Where the only browser that can hold Potoo Bell's page gets its notifications from.
    nonisolated static let webHost = "web.push.apple.com"
    /// Push services no friend runs, so ringing through them shows a friend nothing.
    public nonisolated static let knownHosts: Set<String> = [ntfy, webHost]

    public private(set) var bells: [Bell] = []
    public private(set) var holders = BellHolders.friends
    /// The player's Macs, and those of them that ring the player's other devices.
    public private(set) var macs: Set<Device.ID> = []
    public private(set) var ringingMacs: Set<Device.ID> = []
    /// Whether what was pasted last isn't an address from Potoo Bell.
    public private(set) var isPasteRefused = false
    public var failure: BurrowError?

    private let identity: IdentityModel
    private let services: AppServices
    private let options: NetworkOptionChanges
    @ObservationIgnored private var deviceDetails: [Device.ID: DeviceDetails] = [:]

    init(identity: IdentityModel, services: AppServices, options: NetworkOptionChanges) {
        self.identity = identity
        self.services = services
        self.options = options
    }

    /// A Mac has no Potoo Bell page and no ntfy app.
    public var isOffered: Bool { services.system.device.device.deviceClass != .mac }

    public var offersHolders: Bool { holders == .ownDevices || !macs.isEmpty }

    public var isWebOn: Bool { bells.contains { if case .webPush = $0 { true } else { false } } }

    public var address: URL? {
        bells.lazy.compactMap { if case .post(let url) = $0 { url } else { nil } }.first
    }

    // MARK: Potoo Bell

    /// `waiting` and `call` are what the page shows, in this device's language.
    public func useWeb(_ pasted: String, waiting: String, call: String) async {
        guard let bell = WebPushBell(pasted: pasted, waiting: waiting, call: call) else { return isPasteRefused = true }
        isPasteRefused = await !replaceWeb(with: bell) && failure == .invalid
        if isPasteRefused { failure = nil }
    }

    public func stopWeb() async {
        isPasteRefused = false
        await replaceWeb(with: nil)
    }

    @discardableResult
    private func replaceWeb(with bell: WebPushBell?) async -> Bool {
        await change { options in
            options.bells.removeAll { if case .webPush = $0 { true } else { false } }
            if let bell { options.bells.append(.webPush(bell)) }
        }
    }

    // MARK: ntfy

    public static func newAddress() -> URL {
        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return URL(string: "https://\(ntfy)/potoo-\(String((0..<24).map { _ in letters.randomElement()! }))")!
    }

    public static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https", url.host()?.isEmpty == false, url.pathComponents.contains(where: { $0 != "/" }) else { return nil }
        return url
    }

    public func use(_ address: URL?) async {
        await change { options in
            options.bells.removeAll { if case .post = $0 { true } else { false } }
            if let address { options.bells.append(.post(address)) }
        }
    }

    // MARK: Burrow

    public func reload() async {
        guard let burrow = await identity.settled() else { return }
        let options = await burrow.network.settings().options
        (bells, holders) = (options.bells, options.bellHolders)
    }

    /// Friends knew the addresses so far, so the player's own devices get new ones.
    public func setHolders(_ holders: BellHolders) async {
        await change { options in
            guard options.bellHolders != holders else { return }
            if holders == .ownDevices { options.bells = [] }
            options.bellHolders = holders
        }
    }

    public func followMacs() async {
        guard let burrow = await identity.settled() else { return }
        await withTaskGroup { group in
            group.addTask { await self.followDetails(on: burrow) }
            group.addTask { await self.followDevices(on: burrow) }
        }
    }

    private func followDetails(on burrow: Burrow) async {
        let values = burrow.data.changes(in: OwnRinging.details)
        take((try? await burrow.data.values(in: OwnRinging.details)) ?? [:], on: burrow)
        for await known in values { take(known, on: burrow) }
    }

    private func followDevices(on burrow: Burrow) async {
        for await _ in Observations({ burrow.identity.devices.all.map(\.id) }) { take(deviceDetails, on: burrow) }
    }

    private func take(_ details: [Device.ID: DeviceDetails], on burrow: Burrow) {
        deviceDetails = details
        let listed = Set(burrow.identity.devices.all.map(\.id))
        let known = details.filter { listed.contains($0.key) && $0.value.deviceClass == .mac }
        macs = Set(known.keys)
        ringingMacs = Set(known.filter { $0.value.ringsOthers == true }.keys)
    }

    @discardableResult
    private func change(_ edit: @escaping (inout NetworkOptions) -> Void) async -> Bool {
        guard let burrow = await identity.settled() else { return false }
        let changed = await perform(function: "bells") { () async throws(BurrowError) in
            try await options.make(on: burrow) { options in
                edit(&options)
                options.bells.sort { $0.rank < $1.rank }
            }.get()
        }
        guard let changed else { return false }
        (bells, holders) = (changed.bells, changed.bellHolders)
        return true
    }
}

private extension Bell {
    /// The way that says a call is one goes before the one that only says something is new.
    var rank: Int {
        if case .webPush = self { 0 } else { 1 }
    }
}

extension Data {
    init?(base64URL text: String) {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/").replacing("=", with: "")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

extension WebPushBell {
    init?(pasted text: String, waiting: String, call: String) {
        struct Address: Decodable {
            let url: URL
            let key: String
            let secret: String
            let signer: String
        }
        guard let address = try? JSONDecoder().decode(Address.self, from: Data(text.utf8)), address.url.scheme == "https", address.url.host() == BellWays.webHost,
              let key = Data(base64URL: address.key), let secret = Data(base64URL: address.secret), let signer = Data(base64URL: address.signer),
              let waiting = Self.notice(waiting), let call = Self.notice(call) else { return nil }
        self.init(url: address.url, key: key, secret: secret, signer: signer, waiting: waiting, call: call)
    }

    private static func notice(_ title: String) -> Data? {
        struct Notice: Encodable {
            struct Content: Encodable {
                let title: String
                let navigate: String
                let silent = false
            }
            let web_push = 8030
            let notification: Content
        }
        return try? JSONEncoder().encode(Notice(notification: Notice.Content(title: title, navigate: BellWays.page.absoluteString + "#open")))
    }
}
