import Foundation
import PotooInterface

/// The build id of a game's main code module, read from its NSO header: what cheats and
/// achievement rules are chosen by.
enum MainModule {
    static func buildID(in workFolder: URL, versionFolder: String?) throws(Reason) -> GameBuildID {
        guard let versionFolder else { throw Reason.notFound.with(["module": "main", "why": "no extraction stage"]) }
        let main = workFolder.appending(path: "extract").appending(path: versionFolder).appending(path: "ExeFS/main")
        guard let handle = try? FileHandle(forReadingFrom: main) else { throw Reason.notFound.with(["module": "main"]) }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 0x60) else { throw Reason.damagedFile.with(["module": "main"]) }
        return try buildID(fromHeader: header)
    }

    static func buildID(fromHeader header: Data) throws(Reason) -> GameBuildID {
        let bytes = [UInt8](header)
        guard bytes.count >= 0x60, bytes[0..<4] == [0x4E, 0x53, 0x4F, 0x30] else {
            throw Reason.damagedFile.with(["module": "main", "why": "not an NSO"])
        }
        var id = Array(bytes[0x40..<0x60])
        while id.last == 0 { id.removeLast() }
        guard !id.isEmpty else { throw Reason.damagedFile.with(["module": "main", "why": "empty build id"]) }
        return GameBuildID(id.map { String(format: "%02X", $0) }.joined())
    }
}
