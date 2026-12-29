import Foundation
import PotooInterface

extension SavesModule {
    public func titles() async throws(Reason) -> [TitleID] {
        try await firstHolder()
        let parts = try await reading(store) { [rows] db in try rows.parts(in: db) }
        return Set(parts.map(\.0)).sorted { $0.rawValue < $1.rawValue }
    }

    public func export(_ title: TitleID, playedBy name: String, to folder: URL) async throws(Reason) -> Bool {
        let game = try await ready(title)
        return try await inWorkFolder { module, work async throws(Reason) in
            var copies: [SaveKind: URL] = [:]
            for part in await module.parts(of: title, for: module.slot) {
                if part == .device { try await module.hold(title, for: module.rows, game) }
                guard try await game.runtime.saveReport(of: title, part: part, cloud: nil).local != nil else { continue }
                let copy = work.appendingPathComponent(part.kind.rawValue, isDirectory: true)
                try await game.runtime.exportLocalSave(of: title, part: part, to: copy)
                copies[part.kind] = copy
            }
            guard !copies.isEmpty else { return false }
            try await module.layOut(copies, of: title, playedBy: name, with: game.runtime, in: folder)
            return true
        }
    }

    public func export(_ snapshot: SaveSnapshot, playedBy name: String, to folder: URL) async throws(Reason) {
        let game = try await engine(snapshot.title)
        try await layOut([snapshot.part.kind: snapshot.location], of: snapshot.title, playedBy: name, with: game.runtime, in: folder)
    }

    private func layOut(_ folders: [SaveKind: URL], of title: TitleID, playedBy name: String, with runtime: any EngineRuntime, in folder: URL) async throws(Reason) {
        let policy = await policy(of: title)
        let copies = SaveCopies(title: title, folders: folders, player: name, consoleUser: policy.consoleUser, person: policy.userIDs == .followsPerson ? person : nil)
        try await runtime.layOutSaves(copies, in: folder)
    }

    private func inWorkFolder<Value: Sendable>(_ work: (isolated SavesModule, URL) async throws(Reason) -> Value) async throws(Reason) -> Value {
        let folder = storage.folder(.temporary).appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await work(self, folder)
    }
}
