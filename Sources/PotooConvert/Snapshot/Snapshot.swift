import Foundation

public struct Snapshot: Sendable {
    public let root: URL
    public let manifest: SnapshotManifest

    public init(root: URL, manifest: SnapshotManifest) {
        self.root = root
        self.manifest = manifest
    }

    public static func open(_ root: URL) throws -> Snapshot {
        let manifestURL = root.appendingPathComponent(SnapshotLayout.manifestName)
        guard let data = Files.data(manifestURL) else { throw ConvertError.missingSnapshot(root.path) }
        let manifest: SnapshotManifest
        do { manifest = try JSONDecoder().decode(SnapshotManifest.self, from: data) } catch { throw ConvertError.badManifest("\(error)") }
        try manifest.validate()
        return Snapshot(root: root, manifest: manifest)
    }

    public func files(of device: ManifestDevice) -> DeviceFiles {
        DeviceFiles(device: device, snapshotRoot: root)
    }

    public func cloudFolder(_ cloud: ManifestCloud) -> URL {
        root.appendingPathComponent(SnapshotLayout.cloudFolder).appendingPathComponent(cloud.id)
    }

    public var catalogueFiles: [URL] {
        let folder = root.appendingPathComponent(SnapshotLayout.catalogueFolder)
        return Files.names(in: folder).filter { $0.hasSuffix(".tsv") }.map { folder.appendingPathComponent($0) }
    }

    func relative(_ url: URL) -> String { Files.relativePath(of: url, under: root) }

    func timeZone(of person: String?) -> TimeZone {
        let zone = person.flatMap { manifest.person($0)?.timeZone } ?? manifest.timeZone
        return zone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "UTC")!
    }
}

public struct DeviceFiles: Sendable {
    public let device: ManifestDevice
    let base: URL
    let launcherFolder: URL

    init(device: ManifestDevice, snapshotRoot: URL) {
        self.device = device
        let folder = snapshotRoot.appendingPathComponent(SnapshotLayout.devicesFolder).appendingPathComponent(device.id)
        base = folder.appendingPathComponent(device.kind.isMac ? SnapshotLayout.macRoot : SnapshotLayout.iosContainer)
        launcherFolder = folder.appendingPathComponent(SnapshotLayout.launcherFolder)
    }

    func mac(absolute path: String) -> URL {
        base.appendingPathComponent(path)
    }

    var macHome: String { device.home ?? "" }

    func macGameFolder(_ title: String) -> URL { Files.folder(named: title, in: macSupport("nxnative")) }

    func iosGameFolder(_ title: String) -> URL { Files.folder(named: title, in: documents.appendingPathComponent("games")) }

    func gameFolder(_ title: String) -> URL { device.kind.isMac ? macGameFolder(title) : iosGameFolder(title) }

    func macLibrary(_ relative: String) -> URL { mac(absolute: macHome + "/Library/" + relative) }

    func macSupport(_ relative: String) -> URL { macLibrary("Application Support/" + relative) }

    func macPreferences(_ domain: String) -> URL { macLibrary("Preferences/\(domain).plist") }

    var macPreferencesFolder: URL { macLibrary("Preferences") }

    func container(_ relative: String) -> URL { base.appendingPathComponent(relative) }

    var documents: URL { container("Documents") }

    var iosPreferencesFolder: URL { container("Library/Preferences") }

    func iosPreferences(_ domain: String) -> URL { container("Library/Preferences/\(domain).plist") }

    func launcherJSON(title: String) -> URL { launcherFolder.appendingPathComponent("\(title.uppercased()).json") }

    var launcherTitles: [String] {
        Files.names(in: launcherFolder).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)).uppercased() }
    }

    var deviceUIDFile: URL {
        device.kind.isMac ? macSupport("NX2Apple/device-uid") : container("Library/Application Support/NX2Apple/device-uid")
    }
}

public enum SnapshotLayout {
    public static let manifestName = "manifest.json"
    public static let devicesFolder = "devices"
    public static let macRoot = "root"
    public static let iosContainer = "container"
    public static let launcherFolder = "launcher"
    public static let cloudFolder = "cloud"
    public static let catalogueFolder = "catalogue"

    public static let guide = """
    Snapshot folder layout. Copy files with their real names and folders; nothing is renamed except where it says so.
    First run "potoo-convert prepare <old cloud folder>..." in a Terminal window on the Mac: it downloads cloud files iCloud
    evicted (copying an evicted file fails) and says which save volumes are not mounted.
    Copy so that file dates and extended attributes survive (ditto, cp -Rp or rsync -aX): newest-file times decide ties, and a
    save's hash includes the guest-name attribute of colliding file names. Keep the folder on the Mac's own disk (APFS): copies
    through SMB or exFAT add "._" files that change a save's hash.

    manifest.json
      {
        "format": 1,
        "timeZone": "Europe/Paris",
        "people": [{"id": "ada", "name": "Ada", "burrowPeople": ["<her Burrow person id>"]}],
        "devices": [
          {"id": "mac", "kind": "mac", "owner": "ada", "home": "/Users/ada"},
          {"id": "phone", "kind": "iphone", "owner": "ada"},
          {"id": "tablet", "kind": "ipad", "owner": null, "profiles": {"default": "ben"}}
        ],
        "cloud": [{"id": "container", "owner": "ada"}, {"id": "drive", "owner": "ada"}]
      }
      Devices are listed in the order their play time is laid end to end. "owner" is whose device it is when known;
      "profiles" ties an old player profile id on that device to a person when it cannot be found from the data.
      "burrowPeople" lists the Burrow person ids a person has (needed to match p_<hash> cloud files).

    devices/<device id>/root/        (Mac) the Mac's files under their absolute paths, e.g.
      root/Users/ada/Library/Application Support/NS Port Builder/{library.json,play-sessions.json,artwork/custom}
      root/Users/ada/Library/Application Support/nxnative/<TITLE ID>/{save*,env.txt,cheats,save-location}
      root/Users/ada/Library/Application Support/NX2Apple/device-uid
      root/Users/ada/Library/Preferences/io.github.lumysia.nx2apple-online.plist and org.nxnative.<title id>.plist
      root/Volumes/...                 a library folder or save folder outside the home folder, if the old app used one
      Quit the old app first, or run "killall cfprefsd", so the preference files on disk are current.
    devices/<device id>/container/   (iPhone, iPad) the shell app's data container, pulled with devicectl:
      container/Documents/{games,play-history.json,env.txt,Banners}  container/Library/{Preferences,Application Support/NX2Apple}
    devices/<device id>/launcher/<TITLE ID>.json   optional: that device's build of the game's dm/launcher.json
      (Mac: <game>.app/Contents/Resources/dm/launcher.json; iPhone: inside the game framework). Without it a game's
      saved choices cannot be compared with the build's defaults.
    cloud/<cloud id>/                a copy of an old cloud folder: the iCloud container's Documents folder,
      "iCloud Drive/nxnative Saves" or "iCloud Drive/NX2Apple Saves", each holding <TITLE ID>/*.dmsync and *.uid files.
    catalogue/*.tsv                  docs/env_switches.tsv of the engine checkout the old app was built from (and the
      old app repository's fork/env_switches.tsv); the class column tells settings from diagnostics.
    """
}
