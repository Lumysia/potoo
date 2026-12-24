import Crypto
import Foundation
import PotooInterface

/// The list of a bundle's files that its signature seals (`_CodeSignature/CodeResources`), by the
/// rules codesign writes for a flat bundle and for one with a Contents folder.
struct ResourceSeal {
    static let folder = "_CodeSignature"
    static let file = "CodeResources"
    static let codeFolders = ["Frameworks", "SharedFrameworks", "PlugIns", "Plug-ins", "XPCServices", "Helpers", "MacOS"]

    let root: URL
    let executable: String
    let isDeep: Bool
    /// The code hash of each signed thing inside the bundle, by its path.
    let nested: [String: Data]

    func write() throws(Reason) -> Data {
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: try contents(), format: .xml, options: 0)
            let folder = root.appendingPathComponent(Self.folder, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(Self.file), options: .atomic)
            return data
        } catch {
            throw Reason(error)
        }
    }

    private func contents() throws -> [String: Any] {
        var files: [String: Any] = [:]
        var sealed: [String: Any] = nested.mapValues { ["cdhash": $0, "requirement": "cdhash H\"\($0.map { String(format: "%02x", $0) }.joined())\""] as [String: Any] }
        for path in try paths() {
            let name = (path as NSString).lastPathComponent
            let isResource = !isDeep || path.hasPrefix("Resources/")
            let isLocalized = path.contains(".lproj/") && !path.contains("Base.lproj/")
            let url = root.appendingPathComponent(path)
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
                sealed[path] = ["symlink": target]
                continue
            }
            let content = try Data(contentsOf: url, options: .alwaysMapped)
            if isResource {
                let hash = Data(Insecure.SHA1.hash(data: content))
                files[path] = isLocalized ? ["hash": hash, "optional": true] as [String: Any] : hash
            }
            if path == "Info.plist" || path == "PkgInfo" || name == ".DS_Store" { continue }
            var entry: [String: Any] = ["hash2": Data(SHA256.hash(data: content))]
            if isLocalized { entry["optional"] = true }
            sealed[path] = entry
        }
        return ["files": files, "files2": sealed, "rules": rules, "rules2": sealRules]
    }

    private func paths() throws -> [String] {
        guard let all = FileManager.default.enumerator(atPath: root.path) else { throw Reason.damagedFile.with(["missing": "code"]) }
        var paths: [String] = []
        for case let path as String in all {
            if path == Self.folder || nested[path] != nil {
                all.skipDescendants()
                continue
            }
            let isFolder = all.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
            if !isFolder, path != executable { paths.append(path) }
        }
        return paths
    }

    private var resources: String { isDeep ? "Resources/" : "" }

    private var rules: [String: Any] {
        [
            isDeep ? "^Resources/" : "^.*": true,
            "^\(resources).*\\.lproj/": ["optional": true, "weight": 1000.0] as [String: Any],
            "^\(resources).*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0] as [String: Any],
            "^\(resources)Base\\.lproj/": ["weight": 1010.0],
            "^version.plist$": true,
        ]
    }

    private var sealRules: [String: Any] {
        var rules: [String: Any] = [
            ".*\\.dSYM($|/)": ["weight": 11.0],
            "^(.*/)?\\.DS_Store$": ["omit": true, "weight": 2000.0] as [String: Any],
            "^.*": true,
            "^\(resources).*\\.lproj/": ["optional": true, "weight": 1000.0] as [String: Any],
            "^\(resources).*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0] as [String: Any],
            "^\(resources)Base\\.lproj/": ["weight": 1010.0],
            "^Info\\.plist$": ["omit": true, "weight": 20.0] as [String: Any],
            "^PkgInfo$": ["omit": true, "weight": 20.0] as [String: Any],
            "^embedded\\.provisionprofile$": ["weight": 20.0],
            "^version\\.plist$": ["weight": 20.0],
        ]
        guard isDeep else { return rules }
        rules["^(Frameworks|SharedFrameworks|PlugIns|Plug-ins|XPCServices|Helpers|MacOS|Library/(Automator|Spotlight|LoginItems))/"] = ["nested": true, "weight": 10.0] as [String: Any]
        rules["^Resources/"] = ["weight": 20.0]
        rules["^[^/]+$"] = ["nested": true, "weight": 10.0] as [String: Any]
        return rules
    }
}
