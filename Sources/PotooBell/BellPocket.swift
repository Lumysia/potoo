import BurrowCore
import Foundation
import PotooInterface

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
    private var waiting: URL { folder.appending(path: "waiting", directoryHint: .isDirectory) }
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
