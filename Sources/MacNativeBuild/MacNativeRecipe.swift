import EngineTools
import Foundation
import PotooInterface

extension MacNativeConfig {
    /// The versions Potoo was tried with, oldest first.
    public static let versions = [EngineVersion(name: "1.3.1", commit: "2a0dc186cf7b80399fd2af6667c94d621b34e75c")]

    public static func recipe(keys: String, root: URL) -> MacNativeConfig {
        let python = PythonEnvironment(engine: MacNativeBuilder.id, version: "3.14")
        return MacNativeConfig(
            repository: root.appending(path: "macnative/repository").path,
            python: python.python,
            keys: keys,
            source: EngineSource(origin: "https://github.com/ly05010419/MacNativeGames.git", python: python)
        )
    }
}
