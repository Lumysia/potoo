import PotooBuildHost
import PotooInterface

public enum XcodeFacts {
    public static func toolchain(of xcode: Xcode, sdk: String, path: String) async throws(Reason) -> Toolchain {
        let environment = ToolEnvironment(path: path, variables: ["DEVELOPER_DIR": xcode.developer])
        return Toolchain([
            "xcode": try await Tool.output("/usr/bin/xcodebuild", ["-version"], environment: environment).split(separator: "\n").joined(separator: " "),
            "metal": xcode.compiler.metal,
            "sdk": "\(sdk) " + (try await Tool.output("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-build-version"], environment: environment)),
        ], compiler: xcode.compiler, developer: xcode.developer)
    }

    static func metal(environment: ToolEnvironment) async throws(Reason) -> String {
        String(try await Tool.output("/usr/bin/xcrun", ["metal", "--version"], environment: environment).split(separator: "\n").first ?? "")
    }
}
