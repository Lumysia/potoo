import Foundation
@testable import PotooConvert

final class Snap {
    let root: URL
    private(set) var manifest: SnapshotManifest

    init(people: [ManifestPerson] = [], devices: [ManifestDevice] = [], cloud: [ManifestCloud] = [], timeZone: String? = "UTC") {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-convert-\(UUID().uuidString)", isDirectory: true)
        manifest = SnapshotManifest(timeZone: timeZone, people: people, devices: devices, cloud: cloud)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        writeManifest()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func writeManifest() {
        let data = try! JSONEncoder().encode(manifest)
        try! data.write(to: root.appendingPathComponent("manifest.json"))
    }

    func update(_ change: (inout SnapshotManifest) -> Void) {
        change(&manifest)
        writeManifest()
    }

    func plan() throws -> ConversionPlan { try Converter.plan(snapshotAt: root) }

    func device(_ id: String) -> Tree {
        let device = manifest.device(id)!
        return Tree(base: root.appendingPathComponent("devices/\(id)/\(device.kind.isMac ? "root" : "container")"), home: device.home ?? "")
    }

    func launcher(_ device: String) -> Tree { Tree(base: root.appendingPathComponent("devices/\(device)/launcher"), home: "") }

    func cloud(_ id: String) -> Tree { Tree(base: root.appendingPathComponent("cloud/\(id)"), home: "") }

    var catalogue: Tree { Tree(base: root.appendingPathComponent("catalogue"), home: "") }

    struct Tree {
        let base: URL
        let home: String

        func url(_ path: String) -> URL { base.appendingPathComponent(path) }

        func mac(_ path: String) -> URL { base.appendingPathComponent(home + "/Library/" + path) }

        @discardableResult
        func write(_ path: String, _ text: String, modified: Int64? = nil) -> URL { put(url(path), Data(text.utf8), modified) }

        @discardableResult
        func write(_ path: String, bytes: [UInt8], modified: Int64? = nil) -> URL { put(url(path), Data(bytes), modified) }

        @discardableResult
        func writeMac(_ path: String, _ text: String, modified: Int64? = nil) -> URL { put(mac(path), Data(text.utf8), modified) }

        func directory(_ path: String) { try! FileManager.default.createDirectory(at: url(path), withIntermediateDirectories: true) }

        func plist(_ path: String, _ values: [String: Any]) {
            let data = try! PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
            put(url(path), data, nil)
        }

        func macPlist(_ domain: String, _ values: [String: Any]) { plist(String(home.dropFirst()) + "/Library/Preferences/\(domain).plist", values) }

        func json(_ path: String, _ object: Any) {
            put(url(path), try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), nil)
        }

        func touch(_ path: String, _ modified: Int64) {
            try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(modified))], ofItemAtPath: url(path).path)
        }

        @discardableResult
        private func put(_ target: URL, _ data: Data, _ modified: Int64?) -> URL {
            try! FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! data.write(to: target)
            if let modified { try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(modified))], ofItemAtPath: target.path) }
            return target
        }
    }
}

enum Names {
    static let ada = ManifestPerson(id: "ada", name: "Ada", burrowPeople: ["burrow-ada"])
    static let ben = ManifestPerson(id: "ben", name: "Ben", burrowPeople: ["burrow-ben"])
    static let mac = ManifestDevice(id: "mac", kind: .mac, owner: "ada", home: "/Users/ada")
    static let phone = ManifestDevice(id: "phone", kind: .iphone, owner: "ada")
    static let title = "0100ABCD00000000"
    static let other = "0100EF0100000000"
}

func jsonData(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

extension Snap {
    var scratch: Tree { Tree(base: root.appendingPathComponent("scratch"), home: "") }

    func fingerprint(_ base: URL, device: Bool = true) -> SaveFingerprint {
        try! SavePacker.fingerprint(of: LocalSaveFolders(base: base, includesDeviceSave: device))
    }

    @discardableResult
    func cloudCopy(_ cloud: String, title: String = Names.title, stem: String = "save", marker: String, modified: Int64 = 1_700_000_000, device: Bool = true) -> SaveFingerprint {
        let name = "cp-\(UUID().uuidString)"
        scratch.write("\(name)/save/slot.dat", marker, modified: modified)
        return try! DMSyncWriter.write(save: scratch.url("\(name)/save"), includesDeviceSave: device, title: title, to: self.cloud(cloud).url("\(title)/\(stem).dmsync"))
    }

    func baseline(_ hash: String?, beside save: URL) {
        try! Data("# save sync\nbase\t\(hash ?? "")\n".utf8).write(to: URL(fileURLWithPath: save.path + ".sync"))
    }
}

extension ConversionPlan {
    func person(_ id: String) -> PersonPlan { people.first { $0.person == id }! }

    func questions(_ kind: PlanQuestion.Kind) -> [PlanQuestion] { questions.filter { $0.kind == kind } }
}
