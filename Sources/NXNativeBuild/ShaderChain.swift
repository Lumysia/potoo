import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

actor ShaderChain {
    struct Version: Codable, Hashable {
        struct Shaders: Codable, Hashable {
            var chain: String
            var inputs: String
        }

        var shaders: Shaders
        var isPacked: Bool
    }

    private let checkouts: EngineCheckouts
    private let removed: EngineCheckouts
    private let python: String
    private let environment: ToolEnvironment
    private let file: URL
    private var answers: [String: [String: Version]]

    init(checkouts: EngineCheckouts, removed: EngineCheckouts, python: String, environment: ToolEnvironment, file: URL) {
        self.checkouts = checkouts
        self.removed = removed
        self.python = python
        self.environment = environment
        self.file = file
        answers = (try? JSONDecoder().decode([String: [String: Version]].self, from: Data(contentsOf: file))) ?? [:]
    }

    func version(for title: TitleID, at commit: String) async -> Version? {
        if let known = answers[commit]?[title.rawValue] { return known }
        guard let checkout = checkouts.existing(commit) else { return nil }
        return await read(title, at: commit, in: checkout)
    }

    func learn(_ titles: Set<TitleID>, at commit: String) async throws(Reason) -> Bool {
        var missing: [TitleID] = []
        for title in titles.sorted() where answers[commit]?[title.rawValue] == nil { missing.append(title) }
        guard !missing.isEmpty else { return false }
        let kept = checkouts.existing(commit)
        let checkout: URL
        if let kept { checkout = kept } else { checkout = try await removed.checkout(commit) }
        var isNew = false
        for title in missing where await read(title, at: commit, in: checkout) != nil { isNew = true }
        if kept == nil { try await removed.remove(commit) }
        return isNew
    }

    private func read(_ title: TitleID, at commit: String, in checkout: URL) async -> Version? {
        let tool = checkout.appending(path: "dm/gfx/tools/dmsh_chain.py").path
        var profile = environment
        profile.variables["DM_GAME"] = title.rawValue
        guard let chain = try? await Tool.output(python, [tool], environment: profile),
              let inputs = try? await Tool.output(python, [tool, "--inputs"], environment: profile) else { return nil }
        let version = Version(shaders: Version.Shaders(chain: chain, inputs: inputs), isPacked: ShaderPacks.packs(checkout))
        answers[commit, default: [:]][title.rawValue] = version
        try? JSONEncoder().encode(answers).write(to: file, options: .atomic)
        return version
    }
}
