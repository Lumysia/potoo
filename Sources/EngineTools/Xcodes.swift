import Foundation
import PotooBuildHost
import PotooInterface

public struct Xcode: Hashable, Sendable {
    public var developer: String
    public var compiler: Compiler

    public init(developer: String, compiler: Compiler) {
        self.developer = developer
        self.compiler = compiler
    }
}

public struct XcodeVerdict: Codable, Hashable, Sendable {
    public var fits: Bool
    public var isTested: Bool
    public var needs: String?

    public init(fits: Bool, isTested: Bool = false, needs: String? = nil) {
        self.fits = fits
        self.isTested = isTested
        self.needs = needs
    }

    public static func read(_ output: String) throws(Reason) -> XcodeVerdict {
        guard let line = output.split(separator: "\n").last, let verdict = try? JSONDecoder().decode(XcodeVerdict.self, from: Data(line.utf8)) else {
            throw Reason.unexpected.with(["tool": "engine-compilers"])
        }
        return verdict
    }
}

public actor Xcodes {
    public typealias Find = @Sendable () async -> [Xcode]

    private struct Question: Hashable {
        var commit: String
        var xcode: Xcode
    }

    private let find: Find
    private var verdicts: [Question: XcodeVerdict] = [:]

    public init(find: @escaping Find = Xcodes.installed) {
        self.find = find
    }

    public func pick(for commit: String, asking verdict: @Sendable (Xcode) async throws(Reason) -> XcodeVerdict) async throws(Reason) -> Xcode {
        var newest: Xcode?
        var needs: String?
        for xcode in await find().sorted(by: { $0.compiler > $1.compiler }) {
            let question = Question(commit: commit, xcode: xcode)
            let said: XcodeVerdict
            if let known = verdicts[question] {
                said = known
            } else {
                said = try await verdict(xcode)
                verdicts[question] = said
            }
            if said.fits, said.isTested { return xcode }
            if said.fits, newest == nil { newest = xcode }
            needs = needs ?? said.needs
        }
        if let newest { return newest }
        throw Reason.noCompiler.with(needs.map { ["version": $0] } ?? [:])
    }

    @Sendable public static func installed() async -> [Xcode] {
        var found: [Xcode] = []
        for app in await applications() {
            let developer = app.appending(path: "Contents/Developer").path
            guard let version = try? PropertyListDecoder().decode(Version.self, from: Data(contentsOf: app.appending(path: "Contents/version.plist"))),
                  let metal = await Log("xcodes").attempt("read-metal app=\(app.lastPathComponent)", { try await XcodeFacts.metal(environment: ToolEnvironment(path: tools, variables: ["DEVELOPER_DIR": developer])) }) else { continue }
            found.append(Xcode(developer: developer, compiler: Compiler(version: version.CFBundleShortVersionString, build: version.ProductBuildVersion, metal: metal)))
        }
        return found
    }

    public static func folders() async -> [URL] {
        Array(Set([applicationsFolder, metalToolchains] + (await applications()).map { $0.deletingLastPathComponent().standardizedFileURL }))
    }

    private struct Version: Decodable {
        var CFBundleShortVersionString: String
        var ProductBuildVersion: String
    }

    private static let tools = "/usr/bin:/bin:/usr/sbin:/sbin"
    private static let applicationsFolder = URL(filePath: "/Applications", directoryHint: .isDirectory)
    private static let metalToolchains = URL(filePath: "/System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain", directoryHint: .isDirectory)

    private static func applications() async -> [URL] {
        let listed = (try? await Tool.output("/usr/bin/mdfind", ["kMDItemCFBundleIdentifier == com.apple.dt.Xcode"], environment: ToolEnvironment(path: tools))) ?? ""
        let beside = ((try? FileManager.default.contentsOfDirectory(atPath: applicationsFolder.path)) ?? []).filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
        let paths = listed.split(separator: "\n").map(String.init).filter { !$0.contains("/.Trash") } + beside.map { applicationsFolder.appending(path: $0).path }
        return Set(paths).sorted().map { URL(filePath: $0, directoryHint: .isDirectory) }
    }
}
