import Foundation
import PotooInterface

struct GameIdentity {
    static let fallbackLocalization = "en"
    static let stringsFile = "InfoPlist.strings"

    let app: URL

    var fileName: String { app.deletingPathExtension().lastPathComponent }
    var contents: URL { app.appendingPathComponent("Contents", isDirectory: true) }
    var infoPlist: URL { contents.appendingPathComponent("Info.plist") }
    var resources: URL { contents.appendingPathComponent("Resources", isDirectory: true) }
    var control: URL { resources.appendingPathComponent("control.nacp") }

    func localization(_ name: String) -> URL {
        resources.appendingPathComponent("\(name).lproj", isDirectory: true).appendingPathComponent(Self.stringsFile)
    }

    func isNamed(_ info: [String: Any]) -> Bool {
        info["LSHasLocalizedDisplayName"] as? Bool == true && info["CFBundleDisplayName"] as? String == fileName
    }

    func named(_ info: [String: Any]) -> [String: Any] {
        var info = info
        info["CFBundleDisplayName"] = fileName
        info["LSHasLocalizedDisplayName"] = true
        info["CFBundleDevelopmentRegion"] = Self.fallbackLocalization
        return info
    }

    static func titles(control: Data?, bundleName: String?) -> [String: String] {
        let named = control.map(ControlLanguages.titles(in:)) ?? []
        var titles = Dictionary(named, uniquingKeysWith: { first, _ in first })
        if let fallback = named.first?.title ?? bundleName, !fallback.isEmpty {
            titles[fallbackLocalization] = fallback
        }
        return titles
    }

    static func strings(title: String) throws(Reason) -> Data {
        do {
            return try PropertyListSerialization.data(fromPropertyList: ["CFBundleDisplayName": title, "CFBundleName": title], format: .binary, options: 0)
        } catch {
            throw Reason(error)
        }
    }

    func readInfo() throws(Reason) -> [String: Any] {
        do {
            let data = try Data(contentsOf: infoPlist)
            guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw Reason.malformed.with(["file": "Info.plist"]) }
            return info
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
    }

    func writeNames() throws(Reason) -> Bool {
        let info = try readInfo()
        guard !isNamed(info) else { return false }
        let titles = Self.titles(control: try? Data(contentsOf: control), bundleName: info["CFBundleName"] as? String)
        do {
            for (localization, title) in titles {
                let file = self.localization(localization)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Self.strings(title: title).write(to: file, options: .atomic)
            }
            try PropertyListSerialization.data(fromPropertyList: named(info), format: .xml, options: 0).write(to: infoPlist, options: .atomic)
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
        return true
    }
}
