import Foundation
import PotooInterface

public enum BuildKeys {
    public static func manifestDigest(_ manifest: BuildManifest) throws(Reason) -> Digest {
        .sha256(of: try manifest.canonicalBytes())
    }

    public static func buildKey(manifest: Digest, toolchain: Toolchain, captures: [Digest] = [], layers: [Digest] = []) throws(Reason) -> Digest {
        .sha256(of: try Wire.encode(BuildKeyParts(manifest: manifest, toolchain: toolchain.components, captures: captures.sorted(), layers: layers.isEmpty ? nil : layers.sorted())))
    }

    public static func packages(of manifest: BuildManifest) -> Set<Digest> {
        var all: Set<Digest> = [manifest.base]
        if let update = manifest.update { all.insert(update) }
        all.formUnion(manifest.dlc)
        return all
    }

    public static func sources(of manifest: BuildManifest) -> Set<Digest> {
        packages(of: manifest).union(manifest.codeMods)
    }
}

private struct BuildKeyParts: Encodable {
    var manifest: Digest
    var toolchain: [String: String]
    var captures: [Digest]
    var layers: [Digest]?
}
