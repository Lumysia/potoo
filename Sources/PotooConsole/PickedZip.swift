import Foundation
import PotooInterface
import ZIPFoundation

/// A `.zip` a person picked, read where it is: its files are unpacked one at a time, as they are needed.
struct PickedZip {
    struct File {
        fileprivate let entry: Entry
        var path: String { entry.path }
        var name: String { String(path.split(separator: "/").last ?? "") }
        var size: UInt64 { entry.uncompressedSize }
    }

    private let archive: Archive
    let files: [File]

    /// Nil when `url` is a folder or any other file.
    init?(_ url: URL) throws(Reason) {
        guard ZipFile.isZip(url) else { return nil }
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ZipFile.problem(error)
        }
        files = archive.filter { $0.type == .file && !$0.path.hasPrefix("__MACOSX/") }.map(File.init).sorted { $0.path < $1.path }
    }

    func data(of file: File) throws(Reason) -> Data {
        var data = Data()
        do {
            _ = try archive.extract(file.entry) { data.append($0) }
        } catch {
            throw ZipFile.problem(error)
        }
        return data
    }

    func unpack(_ file: File, to url: URL) throws(Reason) {
        do {
            _ = try archive.extract(file.entry, to: url)
        } catch {
            throw ZipFile.problem(error)
        }
    }
}
