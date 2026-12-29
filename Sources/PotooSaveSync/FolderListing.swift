import Foundation
import PotooInterface

extension ChannelFiles {
    /// A folder that isn't there has no files; one that can't be read is an error, so nobody takes it for empty.
    public func files(in folder: URL) throws(Reason) -> [URL] {
        try listing(folder) { try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) }
    }

    /// With those in the folders inside it.
    public func files(under folder: URL) throws(Reason) -> [URL] {
        try listing(folder) {
            var failure: (any Error)?
            let goesOn: (URL, any Error) -> Bool = { _, error in
                failure = isGone(error) ? failure : error
                return failure == nil
            }
            guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [], errorHandler: goesOn) else { throw CocoaError(.fileReadUnknown) }
            let found = walker.compactMap { $0 as? URL }
            if let failure { throw failure }
            return found
        }
    }

    private func listing(_ folder: URL, _ list: () throws -> [URL]) throws(Reason) -> [URL] {
        do {
            guard try FileManager.default.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
            return try list().filter { file in
                do {
                    return try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                } catch where isGone(error) {
                    return false
                }
            }
        } catch where isGone(error) {
            return []
        } catch {
            throw Reason.cloudUnavailable.with(["step": "list", "code": String((error as NSError).code)])
        }
    }

    private func isGone(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return error.code == Int(ENOENT) }
        return error.domain == NSCocoaErrorDomain && [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(error.code)
    }
}
