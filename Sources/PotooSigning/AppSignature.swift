import Foundation
import PotooInterface

public struct AppSignature: Sendable {
    public let team: String?
    let trusted: Set<Data>
    let certificates: [Certificate]

    init(team: String?, trusted: Set<Data> = [], certificates: [Certificate] = []) {
        self.team = team
        self.trusted = trusted
        self.certificates = certificates
    }

    public init(executable: URL, profile: URL?) {
        let signature = CodeSignature(of: executable)
        let certificates = signature?.certificates ?? []
        let content = profile.flatMap { try? Data(contentsOf: $0) }.flatMap(SignedMessage.content)
        let plist = content.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        self.init(team: certificates.isEmpty ? nil : signature?.team, trusted: Set(plist?["DeveloperCertificates"] as? [Data] ?? []), certificates: certificates)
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
