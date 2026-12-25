import PotooBuildHost
import PotooInterface

public enum XcodeFacts {
    public static func toolchain(sdk: String, environment: ToolEnvironment) async throws(Reason) -> Toolchain {
        Toolchain([
            "xcode": try await Tool.output("/usr/bin/xcodebuild", ["-version"], environment: environment).split(separator: "\n").joined(separator: " "),
            "metal": String(try await Tool.output("/usr/bin/xcrun", ["metal", "--version"], environment: environment).split(separator: "\n").first ?? ""),
            "sdk": "\(sdk) " + (try await Tool.output("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-build-version"], environment: environment)),
        ])
    }
}
