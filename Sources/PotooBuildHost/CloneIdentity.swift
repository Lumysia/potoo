import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Which data stream a file holds on its volume. APFS gives clones of one file the same clone id and
/// moves a file to a new id the moment it is written while it shares blocks, so a file whose identity
/// equals that of a stored, read-only file holds the same bytes. Other file systems have none.
struct CloneIdentity: Hashable {
    var volume: Int64
    var clone: UInt64
    var size: Int64

    var key: String { "\(volume)-\(clone)-\(size)" }

    static func of(_ file: URL) -> CloneIdentity? {
        #if canImport(Darwin)
        var info = stat()
        guard lstat(file.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        var request = attrlist(bitmapcount: u_short(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: attrgroup_t(ATTR_CMN_RETURNED_ATTRS), volattr: 0, dirattr: 0, fileattr: 0, forkattr: attrgroup_t(ATTR_CMNEXT_CLONEID))
        var buffer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(file.path, &request, &buffer, buffer.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes in
            let returned = bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            guard returned.forkattr & attrgroup_t(ATTR_CMNEXT_CLONEID) != 0 else { return nil }
            let clone = bytes.loadUnaligned(fromByteOffset: 4 + MemoryLayout<attribute_set_t>.size, as: UInt64.self)
            return clone == 0 ? nil : CloneIdentity(volume: Int64(info.st_dev), clone: clone, size: Int64(info.st_size))
        }
        #else
        return nil
        #endif
    }
}
