import Foundation
import Observation
import PotooInterface

@Observable
public final class GameSigningModel {
    public struct LockedFile: Hashable, Sendable {
        fileprivate let content: Data
        public let name: String
        public fileprivate(set) var refusedPassword = false
    }

    public private(set) var state = GameSigningState(isRequired: false)
    public private(set) var locked: LockedFile?
    public var failure: Reason?
    public var isOnScreen = false
    private let signing: any GameSigning
    private let changed: () async -> Void

    public init(signing: any GameSigning, changed: @escaping () async -> Void = {}) {
        self.signing = signing
        self.changed = changed
    }

    public func reload() async {
        state = await signing.state()
    }

    public func receive(_ url: URL) async {
        guard url.isFileURL else {
            guard let content = CertificateLink.content(of: url) else { return failure = .signingCertificateUnreadable }
            return await take(content.file, password: content.password)
        }
        let scoped = url.startAccessingScope()
        let content = try? Data(contentsOf: url)
        if scoped { url.stopAccessingScope() }
        if Self.isSystemCopy(url) { try? FileManager.default.removeItem(at: url) }
        guard let content else { return failure = .signingCertificateUnreadable }
        await take(content, password: "")
        guard failure == .signingPasswordWrong else { return }
        failure = nil
        locked = LockedFile(content: content, name: url.lastPathComponent)
    }

    public func unlock(password: String) async {
        guard let file = locked else { return }
        await take(file.content, password: password)
        guard failure == .signingPasswordWrong else { return locked = nil }
        failure = nil
        locked?.refusedPassword = true
    }

    public func forgetLocked() {
        locked = nil
    }

    public func removeCertificate() async {
        failure = await attempt { try await self.signing.removeCertificate() }
        await reload()
        await changed()
    }

    private static func isSystemCopy(_ url: URL) -> Bool {
        #if os(iOS)
        let folder = url.resolvingSymlinksInPath().deletingLastPathComponent()
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
        return folder.lastPathComponent.hasSuffix("Inbox") && folder.path.hasPrefix(home.path + "/")
        #else
        false
        #endif
    }

    private func take(_ file: Data, password: String) async {
        failure = await attempt { try await self.signing.importCertificate(file, password: password) }
        await reload()
        if failure == nil { await changed() }
    }
}
