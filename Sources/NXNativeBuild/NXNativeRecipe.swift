import EngineTools
import Foundation
import PotooInterface

extension NXNativeConfig {
    /// The versions Potoo was tried with, oldest first.
    public static let versions = [EngineVersion(name: "1.0.202612221652+potoo.4", commit: "850a019e0")]

    public static func recipe(keys: String, root: URL) -> NXNativeConfig {
        let python = PythonEnvironment(engine: NXNativeBuilder.id, version: "3.13", packages: [
            "backports.zstd==1.8.1", "capstone==5.0.9", "fonttools==4.69.1", "lz4==4.4.5", "nsz==5.0.0", "zbic==1.0.1.post1",
        ])
        return NXNativeConfig(
            repository: root.appending(path: "nxnative/repository").path,
            python: python.python,
            keys: keys,
            source: EngineSource(origin: "https://github.com/Lumysia/nxnative.git", python: python, programs: ["glslangValidator": "glslang", "xcodegen": "xcodegen", "zstd": "zstd"])
        )
    }
}
