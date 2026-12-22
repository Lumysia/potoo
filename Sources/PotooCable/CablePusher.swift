import Foundation
import PotooInterface

/// Writes the chunks a cabled device still needs straight into their download folders on it,
/// from the files this host stores, in the order the device fetches them. Each chunk is written
/// from where the device already holds every byte, as `CableWantList.partName`, and renamed to
/// `CableWantList.wholeName` at its end; the device's own install takes it from there and
/// checks it. The list is read again every `recheck` bytes, and a chunk the device no longer
/// wants is left where it stopped.
public struct CablePusher: Sendable {
    /// The stored file behind a chunk, by the Burrow file id devices fetch it with; nil when
    /// this host doesn't hold it.
    let stored: @Sendable (Digest) async -> URL?
    let piece: Int
    let recheck: Int64
    let log = Log("cable")

    public init(piece: Int = 8 << 20, recheck: Int64 = 256 << 20, stored: @escaping @Sendable (Digest) async -> URL?) {
        self.stored = stored
        self.piece = piece
        self.recheck = recheck
    }

    /// Serves every device that comes onto the cable, each for as long as it stays there.
    public func serve(_ devices: any CableDevices) async {
        await withTaskGroup(of: Void.self) { group in
            for await device in devices.attached() {
                group.addTask { await serve(device) }
            }
        }
    }

    /// Writes what the device wants, then again each time its list changes, until it leaves.
    public func serve(_ device: any CableDevice) async {
        log.note("device=\(device.name) phase=attached")
        var changes = device.changes().makeAsyncIterator()
        repeat {
            do throws(Reason) {
                try await pushWanted(to: device)
            } catch {
                log.problem("device=\(device.name) phase=push reason=\(error.logged)")
            }
        } while await changes.next() != nil
        log.note("device=\(device.name) phase=detached")
    }

    func pushWanted(to device: any CableDevice) async throws(Reason) {
        var done = Set<Digest>()
        while let (want, file) = try await next(of: device, after: done) {
            done.insert(want.digest)
            try await push(want, from: file, to: device)
        }
    }

    /// The first chunk on the device's list this host holds and hasn't pushed yet this round.
    private func next(of device: any CableDevice, after done: Set<Digest>) async throws(Reason) -> (CableWantList.Want, URL)? {
        let wants = try await wants(of: device)
        for want in wants where !done.contains(want.digest) {
            if let file = await stored(want.digest) { return (want, file) }
        }
        if done.isEmpty, !wants.isEmpty {
            log.note("device=\(device.name) phase=none-held wants=\(wants.count)")
        }
        return nil
    }

    private func wants(of device: any CableDevice) async throws(Reason) -> [CableWantList.Want] {
        guard let data = try await device.read(Self.path(CableWantList.fileName)) else { return [] }
        do {
            return try JSONDecoder().decode(CableWantList.self, from: data).wants
        } catch {
            throw Reason.malformed.with(["list-bytes": String(data.count)])
        }
    }

    private func push(_ want: CableWantList.Want, from file: URL, to device: any CableDevice) async throws(Reason) {
        let folder = Self.path(want.folder)
        let part = folder + "/" + CableWantList.partName
        let whole = folder + "/" + CableWantList.wholeName
        guard try await device.size(of: whole) == nil else { return }
        try await device.makeFolder(folder)
        var offset = max(want.from, try await device.size(of: part) ?? 0)
        let line = "device=\(device.name) chunk=\(want.digest.rawValue)"
        log.note("\(line) phase=writing from=\(offset) size=\(want.size)")
        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: file)
            try source.seek(toOffset: UInt64(offset))
        } catch {
            throw Reason(error)
        }
        defer { try? source.close() }
        var sinceCheck: Int64 = 0
        let started = ContinuousClock.now
        let first = offset
        while offset < want.size {
            guard !Task.isCancelled else { throw Reason.cancelled }
            let data: Data
            do {
                data = try source.read(upToCount: piece) ?? Data()
            } catch {
                throw Reason(error)
            }
            guard !data.isEmpty else { throw Reason.damagedFile }
            try await device.write(data, to: part, at: offset)
            offset += Int64(data.count)
            sinceCheck += Int64(data.count)
            if sinceCheck >= recheck, offset < want.size {
                sinceCheck = 0
                guard try await wants(of: device).contains(where: { $0.digest == want.digest }) else {
                    log.note("\(line) phase=unwanted at=\(offset)")
                    return
                }
            }
        }
        try await device.rename(part, to: whole)
        let seconds = Double((ContinuousClock.now - started).components.seconds) + 1e-3
        log.note("\(line) phase=written bytes=\(offset - first) mbps=\(Int(Double(offset - first) / 1e6 / seconds))")
    }

    static func path(_ relative: String) -> String {
        CableWantList.containerFolder + "/" + relative
    }
}
