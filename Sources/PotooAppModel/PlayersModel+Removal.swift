import BurrowCore
import PotooInterface

/// What the question before removing Potoo's data shows: how much there is, and what stays.
public struct DataRemoval: Hashable, Sendable {
    public var device: DeviceContents
    public var host: HostContents?
    /// Whether an online identity on this Mac may be lost without its recovery phrase.
    public var hasIdentity: Bool

    public var total: Int64 { (device.games ?? 0) + device.others + (host?.total ?? 0) }
}

extension PlayersModel {
    private var thisMacHost: (any ThisMacHost)? { app?.services.thisMac ?? stacks.thisMac }

    /// This Mac as a build host, whoever plays; nil where it can't be one.
    public func thisMac() -> ThisMacHostModel? {
        thisMacHost.map { ThisMacHostModel(host: $0) }
    }

    /// Whether a player's part is being opened or closed, or a new one set up.
    public var isBusy: Bool { opening || joining != nil }

    public func dataRemoval() async -> DataRemoval {
        let host = thisMacHost
        return DataRemoval(
            device: await stacks.data.contents(),
            host: await host?.isSetUp() == true ? await host?.contents() : nil,
            hasIdentity: players.contains(where: \.isOnline)
        )
    }

    /// Removes the build host with its builds, then everything Potoo keeps on this Mac, and ends
    /// the app. Nothing is deleted before the host is gone, so a host that can't be stopped leaves
    /// everything as it was.
    /// Returns why it couldn't.
    public func removeData(for purpose: String) async -> Reason? {
        if let reason = await switchBlocker() { return reason }
        guard !isBusy else { return .busy }
        if players.contains(where: \.isOnline) {
            var refusal: Reason?
            guard await stacks.owner.passes(for: purpose, refused: { refusal = $0 }) else { return refusal }
        }
        await settling?.value
        opening = true
        if let host = thisMacHost, await host.isSetUp() {
            do throws(Reason) {
                try await host.remove(builds: true)
            } catch {
                opening = false
                return error
            }
        }
        let leaving = active
        let burrow = await app?.services.burrow.settled()
        if let burrow { _ = try? await forget(burrow) }
        _ = await closePart(keepingDownloads: false)
        phase = .removingData
        await stacks.rest()
        for player in players where player.isOnline && (burrow == nil || player.id != leaving?.id) { _ = try? await stacks.forget(player.id) }
        do throws(Reason) {
            try await stacks.data.erase()
        } catch {
            opening = false
            phase = .failed(error)
            return error
        }
        await stacks.data.quit()
        return nil
    }
}
