import Crypto
import Foundation
import PotooInterface

extension SessionID {
    /// Short, since a socket's address holds little more than a hundred bytes.
    package func socketPath(named kind: String, in folder: URL = FileManager.default.temporaryDirectory) -> String {
        let name = SHA256.hash(data: Data(rawValue.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(kind)-\(name).sock").path
    }
}
