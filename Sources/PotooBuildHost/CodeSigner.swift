import Foundation
import PotooInterface

/// Signs code bundles with the team's development certificate, once per build, so every device
/// of the team loads the same bytes. The certificate and key stay on the host as a PKCS#12 file.
public struct CodeSigner: Codable, Sendable {
    public var rcodesign: String
    public var p12: String
    public var passwordFile: String

    public init(rcodesign: String, p12: String, passwordFile: String) {
        self.rcodesign = rcodesign
        self.p12 = p12
        self.passwordFile = passwordFile
    }

    public func sign(_ bundle: URL, environment: ToolEnvironment) async throws(Reason) {
        _ = try await Tool.output(rcodesign, ["sign", "--p12-file", p12, "--p12-password-file", passwordFile, bundle.path], environment: environment)
    }

    /// When the certificate, and with it every signature made now, stops being valid.
    public func expiry(environment: ToolEnvironment) async throws(Reason) -> Date {
        let pem = try await Tool.output("/usr/bin/openssl", ["pkcs12", "-in", p12, "-nokeys", "-clcerts", "-passin", "file:\(passwordFile)"], environment: environment)
        let certificate = FileManager.default.temporaryDirectory.appending(path: "signer-\(UUID().uuidString).pem")
        defer { try? FileManager.default.removeItem(at: certificate) }
        guard FileManager.default.createFile(atPath: certificate.path, contents: Data(pem.utf8)) else {
            throw Reason.unexpected.with(["operation": "certificate"])
        }
        let line = try await Tool.output("/usr/bin/openssl", ["x509", "-in", certificate.path, "-noout", "-enddate"], environment: environment)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "MMM d HH:mm:ss yyyy zzz"
        let value = line.replacingOccurrences(of: "notAfter=", with: "").split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard let date = formatter.date(from: value) else { throw Reason.malformed.with(["certificate-end": line]) }
        return date
    }
}
