import Foundation
import PotooInterface

public struct AppSignature: Sendable {
    /// The Apple developer team that signed this copy of the app, nil for a release.
    public let team: String?
    public let hasICloud: Bool
    /// The app's own ID, as its profile names it.
    let identifier: String?
    let memory: Set<MemoryAllowance>
    let trusted: Set<Data>
    let certificates: [Certificate]

    private static let iCloudContainers = "com.apple.developer.ubiquity-container-identifiers"

    init(team: String?, identifier: String? = nil, hasICloud: Bool = true, memory: Set<MemoryAllowance> = Set(MemoryAllowance.allCases), trusted: Set<Data> = [], certificates: [Certificate] = []) {
        self.team = team
        self.identifier = identifier
        self.hasICloud = hasICloud
        self.memory = memory
        self.trusted = trusted
        self.certificates = certificates
    }

    public init(executable: URL, profile: URL?) {
        let signature = CodeSignature(of: executable)
        let certificates = signature?.certificates ?? []
        let content = profile.flatMap { try? Data(contentsOf: $0) }.flatMap(SignedMessage.content)
        let plist = content.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        self.init(team: certificates.isEmpty ? nil : signature?.team, identifier: Self.identifier(signature), hasICloud: Self.hasICloud(signature), memory: Self.memory(signature), trusted: Set(plist?["DeveloperCertificates"] as? [Data] ?? []), certificates: certificates)
    }

    /// A tool that installs the app may sign it for every ID of a team (`TEAM.*`), which names none.
    static func identifier(_ signature: CodeSignature?) -> String? {
        let named = (signature?.entitlements?["application-identifier"] as? String)?.split(separator: ".", maxSplits: 1).last.map(String.init)
        return named.flatMap { $0.hasSuffix("*") ? nil : $0 } ?? signature?.identifier
    }

    static func hasICloud(_ signature: CodeSignature?) -> Bool {
        signature.map { $0.entitlements?[iCloudContainers] != nil } ?? true
    }

    static func memory(_ signature: CodeSignature?) -> Set<MemoryAllowance> {
        guard let signature else { return Set(MemoryAllowance.allCases) }
        return Set(MemoryAllowance.allCases.filter { signature.entitlements?[$0.rawValue] as? Bool == true })
    }

    var signer: Certificate? { team.flatMap { team in certificates.first { $0.team == team } } }

    func refusal(of certificate: Certificate, at time: Date) -> Reason? {
        if let team = certificate.team, team != self.team { return Reason.signingCertificateForAnotherApp.with(["team": team]) }
        if !trusted.isEmpty, !trusted.contains(certificate.bytes) { return .signingCertificateForAnotherApp }
        return certificate.expires <= time ? .signingCertificateExpired : nil
    }
}

#if canImport(Darwin)
extension AppSignature {
    public static let running: AppSignature = {
        guard let executable = Bundle.main.executableURL else { return AppSignature(team: nil) }
        #if os(macOS)
        let profile = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        #else
        let profile = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        #endif
        return AppSignature(executable: executable, profile: profile)
    }()
}
#endif
