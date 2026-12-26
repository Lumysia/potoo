import Foundation

nonisolated public enum CertificateLink {
    private static let host = "certificate"
    private static let fileTypes: Set<String> = ["p12", "pfx"]

    public enum Installer: String, CaseIterable, Identifiable, Sendable {
        case sideStore = "SideStore"
        case altStore = "AltStore"
        case feather = "Feather"

        public var id: Self { self }
        public var name: String { rawValue }

        public var request: URL {
            var address = switch self {
            case .sideStore: "sidestore://certificate"
            case .altStore: "altstore-classic://certificate"
            case .feather: "feather://export-certificate"
            }
            let answer = "\(AppRoute.scheme)://\(host)?cert=$(BASE64_CERT)&password=$(PASSWORD)"
            address += "?callback_template=" + answer.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            return URL(string: address)!
        }
    }

    static func isCertificate(_ url: URL) -> Bool {
        url.isFileURL ? fileTypes.contains(url.pathExtension.lowercased()) : url.scheme == AppRoute.scheme && url.host() == host
    }

    static func content(of url: URL) -> (file: Data, password: String)? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let text = value("cert"), let file = Data(base64Encoded: text.removingPercentEncoding ?? text), !file.isEmpty else { return nil }
        return (file, value("password") ?? "")
    }
}
