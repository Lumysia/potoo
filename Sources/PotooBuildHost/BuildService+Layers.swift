import Foundation
import GRDB
import PotooInterface

extension BuildService {
    static func layers(under update: SourceRow, over base: SourceRow, among rows: [SourceRow]) -> [SourceRow] {
        guard update.isLayered, let top = update.version else { return [] }
        let below = rows.filter { row in
            row.kind == .update && row.title == base.title && row.version.map { $0 > base.version ?? 0 && $0 < top } == true
        }
        return Dictionary(grouping: below, by: \.version).values.compactMap { $0.min { $0.digest < $1.digest } }
    }

    func layers(of manifest: BuildManifest) throws(Reason) -> [Digest] {
        guard let update = manifest.update else { return [] }
        let rows = try database.reading { db in try SourceRow.filter(Column("title") == manifest.title.rawValue).order(Column("version"), Column("digest")).fetchAll(db) }
        guard let top = rows.first(where: { $0.digest == update.rawValue }), top.isLayered, let base = rows.first(where: { $0.digest == manifest.base.rawValue }) else { return [] }
        let readable = try readableSources()
        return Self.layers(under: top, over: base, among: rows.filter { readable.contains($0.digest) }).map { Digest($0.digest) }
    }
}

extension EngineBuilder {
    func format(of package: SourceRow) -> PackageFormat? { packageFormats.format(of: package.name) }

    func combines(_ packages: [SourceRow], at commit: String) -> Bool {
        combines(packages.compactMap(format), layered: packages.contains(where: \.isLayered), at: commit)
    }
}
