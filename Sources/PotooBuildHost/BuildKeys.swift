import Foundation
import PotooInterface

/// The identities a host keys its work by. A request's own id is never part of a key: it only
/// says who waits for the result.
public enum BuildKeys {
    /// What was asked for: equal manifests share one job and one result.
    public static func manifestDigest(_ manifest: BuildManifest) throws(Reason) -> Digest {
        .sha256(of: try manifest.canonicalBytes())
    }

    /// What decides the output: the manifest plus the toolchain the build runs with and any
    /// captured inputs, frozen when the job starts.
    public static func buildKey(manifest: Digest, toolchain: Toolchain, captures: [Digest] = []) throws(Reason) -> Digest {
        .sha256(of: try Wire.encode(BuildKeyParts(manifest: manifest, toolchain: toolchain.components, captures: captures.sorted())))
    }

    /// The game's own packages a manifest names.
    public static func packages(of manifest: BuildManifest) -> Set<Digest> {
        var all: Set<Digest> = [manifest.base]
        if let update = manifest.update { all.insert(update) }
        all.formUnion(manifest.dlc)
        return all
    }

    /// Every source a manifest names, the identity of its build folder's inputs.
    public static func sources(of manifest: BuildManifest) -> Set<Digest> {
        packages(of: manifest).union(manifest.codeMods)
    }
}

private struct BuildKeyParts: Encodable {
    var manifest: Digest
    var toolchain: [String: String]
    var captures: [Digest]
}
