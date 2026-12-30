import BurrowCore
import Foundation
import PotooInterface

public struct RingClaim: Hashable, Sendable {
    public let id: UUID
    /// Whether the caller is the one to ring.
    public let isFirst: Bool
    /// The extension told of it in a notification.
    public let isNotice: Bool
    /// It was answered, declined or missed already.
    public let isOver: Bool
}

/// The folder the app and its notification extension share. Nothing in it is ever locked, since
/// the system ends an app that is suspended while it holds a lock on a shared file: each fact is
/// a file of its own, written whole.
public struct BellPocket: Sendable {
    static let claimsKept: TimeInterval = 40 * 24 * 3600

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    private var pages: URL { folder.appending(path: "pages", directoryHint: .isDirectory) }
    private var pictures: URL { folder.appending(path: "pictures", directoryHint: .isDirectory) }
    private var claims: URL { folder.appending(path: "claims", directoryHint: .isDirectory) }
    private var registrations: URL { folder.appending(path: "registrations", directoryHint: .isDirectory) }
    private var rings: URL { folder.appending(path: "rings", directoryHint: .isDirectory) }
    private var waiting: URL { folder.appending(path: "waiting", directoryHint: .isDirectory) }
    private var hiding: URL { folder.appending(path: "hiding") }
    private var unread: URL { folder.appending(path: "unread") }
    private var current: URL { folder.appending(path: "player") }

    // MARK: Pages

    public func open(_ player: PlayerID) throws(Reason) {
        try write(Data(player.rawValue.utf8), to: current)
    }

    public func keep(_ page: PocketPage) throws(Reason) {
        try write(try Wire.encode(page), to: file(of: page.player))
        dropUnusedPictures()
    }

    /// The open player's page first.
    public func all() -> [PocketPage] {
        let open = (try? Data(contentsOf: current)).map { PlayerID(String(decoding: $0, as: UTF8.self)) }
        return names(in: pages)
            .compactMap { name in (try? Data(contentsOf: pages.appending(path: name))).flatMap { try? Wire.decode(PocketPage.self, from: $0) } }
            .sorted { ($0.player == open ? 0 : 1, $0.player) < ($1.player == open ? 0 : 1, $1.player) }
    }

    public func isOpen(_ player: PlayerID) -> Bool {
        (try? Data(contentsOf: current)) == Data(player.rawValue.utf8)
    }

    public func forget(_ player: PlayerID) {
        remove(file(of: player))
        remove(claims(of: player))
        remove(registrations.appending(path: player.rawValue))
        remove(rings(of: player))
        if isOpen(player) { remove(current) }
        dropUnusedPictures()
    }

    private func dropUnusedPictures() {
        let used = all().reduce(into: Set()) { $0.formUnion($1.pictures) }
        for name in names(in: pictures) where !used.contains(name) { remove(pictures.appending(path: name)) }
    }

    // MARK: Pictures

    public func picture(_ name: String) -> Data? {
        try? Data(contentsOf: pictures.appending(path: name))
    }

    public func hasPicture(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: pictures.appending(path: name).path)
    }

    public func keep(picture: Data, as name: String) throws(Reason) {
        try write(picture, to: pictures.appending(path: name))
    }

    // MARK: Claims

    /// Whether the caller is the one to show `message`: the app and the extension both ask, and
    /// only the first gets a yes.
    public func claim(_ message: MessageID, for player: PlayerID) -> Bool {
        let claims = claims(of: player)
        do {
            try FileManager.default.createDirectory(at: claims, withIntermediateDirectories: true)
            try Data().write(to: claims.appending(path: message.fileName), options: .withoutOverwriting)
            return true
        } catch CocoaError.fileWriteFileExists {
            return false
        } catch {
            return true
        }
    }

    public func dropOldClaims(now: Date = Date()) {
        for player in names(in: claims) {
            let folder = claims.appending(path: player, directoryHint: .isDirectory)
            for name in names(in: folder) {
                let file = folder.appending(path: name)
                guard let made = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(made) > Self.claimsKept else { continue }
                remove(file)
            }
        }
    }

    // MARK: Rings

    private struct Ring: Codable {
        var id: UUID
        var until: Date
        var isNotice = false
        var isOver = false

        /// Whether a call that rings until `end` is this one, heard of again. One that is dealt
        /// with leaves room for the next, which ends later.
        func covers(until end: Date, now: Date) -> Bool {
            until > now && !(isOver && end > until.addingTimeInterval(BellPocket.spread))
        }
    }

    /// How far apart the app and the extension may put the end of the same call.
    static let spread: TimeInterval = 5

    /// The one call that rings in `scope`. The app and the extension both ask, and both get the
    /// id the first of them chose; two people who start at the same moment make one call too.
    public func ring(in scope: Scope, for player: PlayerID, until: Date, now: Date = Date()) -> RingClaim {
        let folder = rings(of: player, in: scope)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ring = Ring(id: UUID(), until: until)
        for _ in 0..<Self.tries {
            let last = newestRing(in: folder)
            if let last, last.ring.covers(until: until, now: now) {
                return RingClaim(id: last.ring.id, isFirst: false, isNotice: last.ring.isNotice, isOver: last.ring.isOver)
            }
            let number = (last?.number ?? 0) + 1
            do {
                try Wire.encode(ring).write(to: folder.appending(path: "\(number)"), options: .withoutOverwriting)
                for old in numbers(in: folder) where old < number { remove(folder.appending(path: "\(old)")) }
                break
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                break
            }
        }
        return RingClaim(id: ring.id, isFirst: true, isNotice: false, isOver: false)
    }

    /// The system wouldn't ring for this call, so a notification tells of it.
    public func showAsNotice(_ call: UUID, in scope: Scope, for player: PlayerID) {
        change(call, in: rings(of: player, in: scope)) { $0.isNotice = true }
    }

    /// The call is dealt with. It is kept until its time is over, as its bell may still come.
    public func stopRing(_ call: UUID, in scope: Scope, for player: PlayerID) {
        change(call, in: rings(of: player, in: scope)) { $0.isOver = true }
    }

    private static let tries = 20

    private func change(_ call: UUID, in folder: URL, _ change: (inout Ring) -> Void) {
        guard var last = newestRing(in: folder), last.ring.id == call else { return }
        change(&last.ring)
        try? write(Wire.encode(last.ring), to: folder.appending(path: "\(last.number)"))
    }

    /// The other process may have made the file and not filled it yet.
    private func newestRing(in folder: URL) -> (number: Int, ring: Ring)? {
        for _ in 0..<Self.tries {
            guard let number = numbers(in: folder).max() else { return nil }
            if let ring = (try? Data(contentsOf: folder.appending(path: "\(number)"))).flatMap({ try? Wire.decode(Ring.self, from: $0) }) { return (number, ring) }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return numbers(in: folder).max().map { ($0, Ring(id: UUID(), until: .distantPast)) }
    }

    private func numbers(in folder: URL) -> [Int] { names(in: folder).compactMap(Int.init) }

    // MARK: Hiding

    /// Whether a push may go without a notification here, known since the system first took a
    /// call for one. Where it may not, hiding a push shows its own words instead.
    public var mayHide: Bool { FileManager.default.fileExists(atPath: hiding.path) }

    public func learnToHide() {
        if !mayHide { try? write(Data(), to: hiding) }
    }

    // MARK: Registrations

    func registration(of player: PlayerID) -> BellRegistration? {
        (try? Data(contentsOf: registrations.appending(path: player.rawValue))).flatMap { try? Wire.decode(BellRegistration.self, from: $0) }
    }

    func keep(_ registration: BellRegistration, of player: PlayerID) throws(Reason) {
        try write(try Wire.encode(registration), to: registrations.appending(path: player.rawValue))
    }

    // MARK: The badge

    /// The app's own count, which takes in everything the extension counted meanwhile.
    public func settle(unread count: Int) throws(Reason) {
        try write(Data(String(count).utf8), to: unread)
        remove(waiting)
    }

    /// The badge once `message`, which the app doesn't have yet, is counted too.
    func badge(with message: MessageID) -> Int {
        try? write(Data(), to: waiting.appending(path: message.fileName))
        let known = (try? Data(contentsOf: unread)).flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
        return known + names(in: waiting).count
    }

    // MARK: Files

    private func file(of player: PlayerID) -> URL { pages.appending(path: player.rawValue) }

    private func claims(of player: PlayerID) -> URL { claims.appending(path: player.rawValue, directoryHint: .isDirectory) }

    private func rings(of player: PlayerID) -> URL { rings.appending(path: player.rawValue, directoryHint: .isDirectory) }

    private func rings(of player: PlayerID, in scope: Scope) -> URL { rings(of: player).appending(path: scope.thread, directoryHint: .isDirectory) }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private func write(_ data: Data, to file: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private func remove(_ item: URL) {
        try? FileManager.default.removeItem(at: item)
    }
}

private extension MessageID {
    var fileName: String { "\(scope.thread)-\(author)-\(sequence)" }
}
