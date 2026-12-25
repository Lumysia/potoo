import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooInterface

extension BuildHostServer {
    struct Arrival {
        let request: BuildRequest
        let person: PersonRef
        let task: Task<Void, Never>
    }

    func handle(_ message: Message) async {
        guard case .app(let payload) = message.content else { return }
        let person = PersonRef(message.sender)
        do {
            switch payload.kind.rawValue {
            case BuildRequest.descriptor.name:
                try await take(try BuildRequest.decoded(from: payload.bytes, version: payload.version), from: person, with: message.attachments)
            case BuildCancel.descriptor.name:
                try await withdraw(try BuildCancel.decoded(from: payload.bytes, version: payload.version).request, from: person)
            case HeldChunks.descriptor.name:
                try await service.hold(try HeldChunks.decoded(from: payload.bytes, version: payload.version), from: person)
            default:
                break
            }
        } catch {
            Self.log("\(payload.kind.rawValue) from \(message.sender.shortCode) not taken: \(error)")
        }
    }

    /// Files arrive in their own time, so a device that stops sending holds up nobody else.
    private func take(_ request: BuildRequest, from person: PersonRef, with attachments: [Attachment]) async throws(Reason) {
        guard try await !service.knows(request.id), arrivals[request.id] == nil else { return }
        Self.log("request \(request.id) for \(request.manifest.title) \(request.manifest.target.platform)")
        guard !attachments.isEmpty else { return await admit(request, from: person, with: []) }
        arrivals[request.id] = Arrival(request: request, person: person, task: Task {
            await self.admit(request, from: person, with: attachments)
            if !Task.isCancelled { self.arrivals[request.id] = nil }
        })
    }

    private func admit(_ request: BuildRequest, from person: PersonRef, with attachments: [Attachment]) async {
        do {
            try await service.checkOffered(request.manifest)
            try await importMods(of: request, from: attachments)
            try await service.receive(request, from: person)
        } catch {
            guard !Task.isCancelled else { return }
            Self.log("request \(request.id) refused: \(error)")
            do {
                try await service.refuse(request, from: person, because: error)
            } catch {
                Self.log("refusal of \(request.id) not kept: \(error)")
            }
        }
    }

    private func withdraw(_ request: BuildRequestID, from person: PersonRef) async throws(Reason) {
        if let arrival = arrivals[request], arrival.person == person {
            arrivals[request] = nil
            arrival.task.cancel()
            await arrival.task.value
            try await service.withdraw(arrival.request, from: person)
        }
        try await service.cancel(request, from: person)
    }

    func stopArrivals(from person: PersonRef? = nil) {
        for (id, arrival) in arrivals where person == nil || arrival.person == person {
            arrival.task.cancel()
            arrivals[id] = nil
        }
    }

    private func importMods(of request: BuildRequest, from attachments: [Attachment]) async throws(Reason) {
        guard !attachments.isEmpty else { return }
        try BuildRequest.checkAttachments(attachments.map(\.file.size))
        let own = try ContentStore.fileName(of: .sha256(of: Data(request.id.rawValue.utf8)))
        let folder = incoming.appending(path: own)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "incoming")
        defer { try? FileManager.default.removeItem(at: folder) }
        for attachment in attachments {
            let name = URL(filePath: attachment.name).lastPathComponent
            let location = FileLocation(root: Self.incomingRoot, path: "\(own)/\(name)")
            let file = folder.appending(path: name)
            try await Self.finish(burrow.files.fetch(attachment.file, to: location))
            let digest = try Digest.sha256(ofFile: file)
            guard request.manifest.codeMods.contains(digest) else {
                throw Reason.malformed.with(["mod": digest.rawValue])
            }
            _ = try await service.importCodeMod(file)
        }
    }

    static func finish(_ fetch: any FileFetch) async throws(Reason) {
        for await progress in fetch.progress {
            switch progress.state {
            case .done: return
            case .failed(let error): throw Reason(burrow: error)
            default: continue
            }
        }
        await fetch.cancel()
        throw Reason.cancelled
    }
}
