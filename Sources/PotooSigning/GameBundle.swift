import Foundation
import PotooInterface

public struct GameBundle: Sendable {
    public let url: URL
    private let root: URL
    private let isDeep: Bool

    public init(_ url: URL) {
        self.url = url
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        isDeep = FileManager.default.fileExists(atPath: contents.path)
        root = isDeep ? contents : url
    }

    private var signature: CodeSignature? {
        (try? info()).flatMap { CodeSignature(of: root.appendingPathComponent($0.executable)) }
    }

    /// `name` is the identifier the code has to be signed under; nil for its own.
    public func isSigned(by identity: SigningIdentity?, as name: String? = nil) -> Bool {
        guard let info = try? info(), let signature = CodeSignature(of: root.appendingPathComponent(info.executable)), signature.seals(info.bytes, as: .info), signature.identifier == name ?? info.identifier else { return false }
        let certificates = signature.certificates
        return identity.map { certificates.contains($0.certificate) } ?? certificates.isEmpty
    }

    public var team: String? {
        signature.flatMap { $0.certificates.isEmpty ? nil : $0.team }
    }

    var certificates: [Certificate] { signature?.certificates ?? [] }

    /// Signs what is inside first and the bundle's own program last, so an interrupted signing
    /// leaves the old signature's program, which says by itself that it has to be signed again.
    public func sign(by identity: SigningIdentity?, as name: String? = nil, at time: Date = Date()) throws(Reason) {
        let info = try info()
        let signer = CodeSigner(identity: identity, time: time)
        let seal = ResourceSeal(root: root, executable: info.executable, isDeep: isDeep, nested: try signNested(besides: info.executable, with: signer))
        try signer.sign(root.appendingPathComponent(info.executable), identifier: name ?? info.identifier, info: info.bytes, resources: try seal.write())
    }

    private struct Info {
        var bytes: Data
        var executable: String
        var identifier: String
    }

    private func info() throws(Reason) -> Info {
        let file = root.appendingPathComponent("Info.plist")
        guard let bytes = try? Data(contentsOf: file),
              let info = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String, let identifier = info["CFBundleIdentifier"] as? String,
              !executable.contains("/") else { throw Reason.damagedFile.with(["file": "Info.plist"]) }
        return Info(bytes: bytes, executable: isDeep ? "MacOS/\(executable)" : executable, identifier: identifier)
    }

    private func signNested(besides executable: String, with signer: CodeSigner) throws(Reason) -> [String: Data] {
        guard isDeep else { return [:] }
        var nested: [String: Data] = [:]
        for folder in ResourceSeal.codeFolders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []
            for path in names.map({ "\(folder)/\($0)" }) where path != executable {
                let item = root.appendingPathComponent(path)
                if let directory = try? Data(contentsOf: item.appendingPathComponent("Contents/\(ResourceSeal.folder)/CodeDirectory")) {
                    nested[path] = CodeSignature.codeHash(of: directory)
                } else if MachO.isCode(item) {
                    try signer.sign(item, identifier: CodeSignature(of: item)?.identifier ?? item.lastPathComponent)
                    nested[path] = CodeSignature(of: item)?.codeHash
                }
            }
        }
        return nested
    }
}

extension DeviceSigner: BundleSigner {
    public func prepare(bundle: URL) throws(Reason) { try prepare(GameBundle(bundle)) }

    public func blocker(ofBundle bundle: URL) -> Reason? { blocker(of: GameBundle(bundle)) }
}
