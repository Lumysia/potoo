import Foundation
import PotooBuildHost
import PotooInterface

/// What decides a game's shader library besides the game itself: the engine's translation chain
/// and the shader inputs of the game's profile, both as the engine's own `dmsh_chain.py` states
/// them. A commit never changes, so each answer is asked for once.
actor ShaderChain {
    struct Version: Hashable {
        var chain: String
        var inputs: String
    }

    private struct Question: Hashable {
        var title: TitleID
        var commit: String
    }

    private let checkouts: EngineCheckouts
    private let python: String
    private let environment: ToolEnvironment
    private var answers: [Question: Version] = [:]

    init(checkouts: EngineCheckouts, python: String, environment: ToolEnvironment) {
        self.checkouts = checkouts
        self.python = python
        self.environment = environment
    }

    /// Nil when the engine at `commit` isn't on this host or has no profile of the game.
    func version(for title: TitleID, at commit: String) async -> Version? {
        let question = Question(title: title, commit: commit)
        if let known = answers[question] { return known }
        guard let checkout = checkouts.existing(commit) else { return nil }
        let tool = checkout.appending(path: "dm/gfx/tools/dmsh_chain.py").path
        var profile = environment
        profile.variables["DM_GAME"] = title.rawValue
        guard let chain = try? await Tool.output(python, [tool], environment: profile),
              let inputs = try? await Tool.output(python, [tool, "--inputs"], environment: profile) else { return nil }
        let version = Version(chain: chain, inputs: inputs)
        answers[question] = version
        return version
    }
}
