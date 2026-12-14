#if os(macOS)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBurrow
import PotooInterface
import ServiceManagement

/// This Mac as a build host: the app's own nx2potoo runs as a launch agent of the app, serving
/// the folder the person chose with the person as owner, and the app takes the host's friend
/// request itself, so nobody edits a file or types a code.
actor LocalBuildHost: ThisMacHost {
    static let agentPlist = "io.github.lumysia.potoo.build-host.plist"

    var burrow: Burrow?
    var follower: Task<Void, Never>?

    func connect(_ burrow: Burrow) async {
        self.burrow = burrow
        let events = burrow.events()
        follower = Task { [weak self] in
            for await event in events {
                guard case .friendRequestReceived(let introduction) = event else { continue }
                await self?.welcome(introduction.person)
            }
        }
        await Self.registerUpdatedProgram()
        if let card = Self.card(), let host = BurrowCore.PersonID(card.person) {
            let relation = await MainActor.run { burrow.friends.directory.person(host)?.relation }
            if relation == .requestReceived { await welcome(host) }
        }
    }

    /// Stops following the player's Burrow when their part of the app closes; the agent keeps
    /// serving the owner it has.
    func disconnect() {
        follower?.cancel()
        follower = nil
        burrow = nil
    }

    func state() async -> ThisMacHostState {
        guard let settings = Self.settings() else { return .off }
        let folder = URL(filePath: settings.root, directoryHint: .isDirectory)
        switch Self.agent.status {
        case .enabled: return .on(folder: folder, name: Self.card()?.name)
        case .requiresApproval: return .needsApproval(folder: folder)
        default: return .off
        }
    }

    func turnOn(folder: URL) async throws(Reason) {
        guard let burrow else { throw .noOnlineIdentity }
        let owner: Invite
        do {
            owner = try await burrow.friends.makeInvite(uses: 1, validFor: .seconds(7 * 24 * 3600))
        } catch {
            throw Reason(burrow: error)
        }
        do {
            try FileManager.default.createDirectory(at: LocalHostSettings.appFolder, withIntermediateDirectories: true)
            try Self.save(LocalHostSettings(root: folder.path, owner: owner.link.absoluteString, program: Self.program))
            try? await Self.agent.unregister()
            try Self.agent.register()
        } catch {
            throw Reason.unexpected.with(["operation": "start-build-host", "error": String(describing: error)])
        }
    }

    func makesPipelineArchives() async -> Bool {
        Self.settings()?.pipelineArchives ?? false
    }

    func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        guard var settings = Self.settings() else { return }
        settings.pipelineArchives = on
        do {
            try Self.save(settings)
            if Self.agent.status == .enabled {
                try? await Self.agent.unregister()
                try Self.agent.register()
            }
        } catch {
            throw Reason.unexpected.with(["operation": "set-pipeline-archives", "error": String(describing: error)])
        }
    }

    func turnOff() async throws(Reason) {
        do {
            try await Self.agent.unregister()
            try? FileManager.default.removeItem(at: LocalHostSettings.file)
        } catch {
            throw Reason.unexpected.with(["operation": "stop-build-host", "error": String(describing: error)])
        }
    }

    private func welcome(_ person: BurrowCore.PersonID) async {
        guard let burrow, Self.card()?.person == person.description else { return }
        try? await burrow.friends.accept(person)
    }

    private static var agent: SMAppService { SMAppService.agent(plistName: agentPlist) }

    private static var program: String? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/MacOS/nx2potoo")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return "\(size.int64Value)-\(modified.timeIntervalSince1970)"
    }

    private static func registerUpdatedProgram() async {
        guard var settings = settings(), agent.status == .enabled, let program, settings.program != program else { return }
        settings.program = program
        try? await agent.unregister()
        try? agent.register()
        try? save(settings)
    }

    private static func save(_ settings: LocalHostSettings) throws {
        try JSONEncoder().encode(settings).write(to: LocalHostSettings.file, options: .atomic)
    }

    private static func settings() -> LocalHostSettings? {
        guard let data = try? Data(contentsOf: LocalHostSettings.file) else { return nil }
        return try? JSONDecoder().decode(LocalHostSettings.self, from: data)
    }

    private static func card() -> HostCard? {
        guard let settings = settings(),
              let data = try? Data(contentsOf: URL(filePath: settings.root, directoryHint: .isDirectory).appending(path: HostCard.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostCard.self, from: data)
    }
}
#endif
