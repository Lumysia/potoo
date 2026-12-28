import Foundation
import PotooInterface

/// The cheats of a build as `ConsoleCheats` hands them to a launch, for an engine that reads them in a form of its own.
package struct HandedCheats: Hashable, Sendable {
    package struct Cheat: Hashable, Sendable {
        package var name: String
        package var code: [String]
        package var isAlways = false
        package var isOn = false
    }

    package let build: String
    package let cheats: [Cheat]

    package init(in folder: URL, of build: GameBuildID) {
        let name = BuildName.of(build)
        let on = ConsoleCheats.choices(in: ConsoleCheats.engineFile(name, "enabled", in: folder))
        let file = CheatFile((try? String(contentsOf: ConsoleCheats.engineFile(name, "txt", in: folder), encoding: .utf8)) ?? "")
        self.build = name
        cheats = file.entries.filter { $0.isAlways && $0.hasCode }.map { Cheat(name: $0.name, code: Self.code(of: $0), isAlways: true) }
            + file.choices.map { Cheat(name: $0.key, code: Self.code(of: $0.entry), isOn: on.contains($0.key)) }
    }

    private static func code(of entry: CheatFile.Entry) -> [String] {
        entry.lines.filter { CheatFile.words(in: $0) == .code }
    }
}
