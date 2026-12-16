import Foundation
import Observation
import PotooInterface

@Observable
public final class ThisMacHostModel {
    public private(set) var state: ThisMacHostState = .off
    public private(set) var folders: HostFolders?
    public private(set) var people: [HostPerson] = []
    public private(set) var makesPipelineArchives = false
    public var failure: Reason?
    private let host: any ThisMacHost

    public init(host: any ThisMacHost) {
        self.host = host
    }

    public var isOn: Bool {
        if case .off = state { false } else { true }
    }

    public func reload() async {
        state = await host.state()
        folders = await host.folders()
        people = await host.people()
        makesPipelineArchives = await host.makesPipelineArchives()
    }

    /// Keeps the page current while it is shown: the host reports as it reads the folders.
    public func follow() async {
        let changes = await host.changes()
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func setMakesPipelineArchives(_ on: Bool) async {
        failure = await attempt { try await self.host.setMakesPipelineArchives(on) }
        await reload()
    }

    public func turnOn() async {
        failure = await attempt { try await self.host.turnOn() }
        await reload()
    }

    public func turnOff() async {
        failure = await attempt { try await self.host.turnOff() }
        await reload()
    }

    public func addGameFolders(_ folders: [URL]) async {
        failure = await attempt { try await self.host.addGameFolders(folders) }
        await reload()
    }

    public func removeGameFolder(_ folder: URL) async {
        failure = await attempt { try await self.host.removeGameFolder(folder) }
        await reload()
    }

    /// The owner's answer about someone at the host: allow a request, or decline it or remove
    /// a person allowed before.
    public func answer(_ person: HostPerson, allow: Bool) async {
        failure = await attempt { try await self.host.answer(person.id, allow: allow) }
        await reload()
    }

    public func setOutput(_ folder: URL?) async {
        failure = await attempt { try await self.host.setOutput(folder) }
        await reload()
    }
}
