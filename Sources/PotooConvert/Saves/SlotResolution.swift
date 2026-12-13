import Foundation

struct SlotCandidate: Sendable {
    var copy: SaveCopy
    var ancestor: String?
    var deviceOrder: Int
}

struct SlotOutcome: Sendable {
    var candidate: SlotCandidate?
    var alternatives: [SaveAlternative] = []
    var questions: [PlanQuestion] = []
    var reasons: [String] = []
    var claimedCloudFiles: [CloudFileKey] = []
}

struct SlotResolver: Sendable {
    let snapshot: Snapshot
    let cloud: CloudFolders
    let device: ManifestDevice
    let deviceOrder: Int

    func resolve(title: String, profile: PlayerProfile?, slots: [(scan: BaseScan, slot: LocalSlot)]) -> SlotOutcome {
        var outcome = SlotOutcome()
        guard let primary = slots.first(where: { !$0.slot.fingerprint.isEmpty }) ?? slots.first else { return outcome }
        let slotNumber = primary.slot.slot
        let local = primary.slot
        let others = slots.filter { $0.scan.base != primary.scan.base && !$0.slot.fingerprint.isEmpty }
        for other in others where other.slot.fingerprint.hash != local.fingerprint.hash {
            outcome.alternatives.append(SaveAlternative(copy: copy(of: other.slot, scan: other.scan), reason: "a second copy found at \(snapshot.relative(other.scan.base.url)) (\(other.scan.base.source.rawValue)), different from the one the old app plays from"))
            outcome.questions.append(question(.saveLocationsDiffer, title, slotNumber, "Two different saves for slot \(slotNumber) in two places on \(device.id)", [
                "kept as the save: \(snapshot.relative(primary.scan.base.url)) (\(primary.scan.base.source.rawValue)), newest file \(stamp(local.fingerprint.saved))",
                "other: \(snapshot.relative(other.scan.base.url)) (\(other.scan.base.source.rawValue)), newest file \(stamp(other.slot.fingerprint.saved))",
            ]))
        }
        let found = cloudFiles(title: title, slot: slotNumber, profile: profile)
        outcome.claimedCloudFiles = found.all.map { CloudFileKey(cloud: $0.cloud.id, title: title, name: $0.stem) }
        let readable = found.readable
        let ownStem = found.all.first?.stem
        let ownUnreadable = found.all.filter { $0.stem == ownStem && !$0.file.isReadable }.map(\.file)
        let preferred = ownUnreadable.isEmpty ? readable.first : nil
        let verdict = SaveDecision.decide(local: local.fingerprint.hash, base: local.baseline, cloud: preferred?.file.hash, cloudReadable: ownUnreadable.isEmpty)
        let localCopy = copy(of: local, scan: primary.scan, verdict: verdict)
        let usedCloud = preferred.map { cloudCopy($0, slot: local, verdict: verdict) }
        for stale in readable where stale.file.path != preferred?.file.path && stale.file.hash != preferred?.file.hash {
            guard let preferred else {
                outcome.alternatives.append(SaveAlternative(copy: cloudCopy(stale, slot: local, verdict: nil), reason: "a cloud copy under another name, not used while the file this player's baseline belongs to cannot be read"))
                continue
            }
            let newer = (stale.file.saved ?? .distantPast) > (preferred.file.saved ?? .distantPast)
            outcome.alternatives.append(SaveAlternative(copy: cloudCopy(stale, slot: local, verdict: nil), reason: newer ? "another cloud copy of this player's save, newer than the one used" : "an older cloud copy of this player's save (the old name or another cloud folder)"))
            if newer { outcome.questions.append(question(.cloudCopiesDiffer, title, slotNumber, "Cloud copies of slot \(slotNumber) differ, and the one not used is newer", ["used: \(preferred.file.path)", "newer: \(stale.file.path)"])) }
        }
        decide(verdict, local: local, localCopy: localCopy, cloudCopy: usedCloud, unreadable: ownUnreadable, title: title, into: &outcome)
        return outcome
    }

    private func decide(_ verdict: SaveVerdict, local: LocalSlot, localCopy: SaveCopy, cloudCopy: SaveCopy?, unreadable: [CloudSaveFile], title: String, into outcome: inout SlotOutcome) {
        func choose(_ copy: SaveCopy, others: [SaveCopy], why: String, otherReason: String) {
            outcome.candidate = SlotCandidate(copy: copy, ancestor: local.baseline, deviceOrder: deviceOrder)
            outcome.reasons.append("\(device.id): " + why)
            outcome.alternatives += others.map { SaveAlternative(copy: $0, reason: otherReason) }
        }
        switch verdict {
        case .noSave:
            break
        case .same:
            choose(localCopy, others: [], why: "this device's save and the cloud copy are the same save", otherReason: "")
        case .localOnly:
            choose(localCopy, others: [], why: "no cloud copy and the device never synced one, so the device's own save is the only one", otherReason: "")
        case .localNewer:
            choose(localCopy, others: cloudCopy.map { [$0] } ?? [], why: "the cloud copy is still the one last synced and this device changed since, so the device's save is newer", otherReason: "the cloud copy last synced, older than the device's save")
        case .cloudNewer:
            if local.fingerprint.isEmpty {
                choose(cloudCopy!, others: [], why: "this device has no save of its own, the cloud copy is used", otherReason: "")
            } else {
                choose(cloudCopy!, others: [localCopy], why: "the device's save is the one last synced and the cloud copy changed since, so the cloud copy is newer", otherReason: "this device's older save, kept by the old app's sync as a backup would be")
            }
        case .bothChanged:
            let cloudIsNewer = (cloudCopy?.fingerprint.saved ?? .distantPast) > (local.fingerprint.saved ?? .distantPast)
            let (winner, loser) = cloudIsNewer ? (cloudCopy!, localCopy) : (localCopy, cloudCopy!)
            choose(winner, others: [loser], why: "both the device's save and the cloud copy changed since they last agreed; the engine would take the newer, which is the \(cloudIsNewer ? "cloud copy" : "device's save")", otherReason: "changed on the other side since the last sync, older")
            outcome.questions.append(question(.bothChanged, title, local.slot, "Slot \(local.slot) changed on \(device.id) and in the cloud since they last agreed", [
                "device save: newest file \(stamp(localCopy.fingerprint.saved)), hash \(localCopy.fingerprint.hash ?? "-")",
                "cloud copy: saved \(stamp(cloudCopy?.fingerprint.saved)), hash \(cloudCopy?.fingerprint.hash ?? "-")",
                "default pick: the \(cloudIsNewer ? "cloud copy" : "device save") (newer)",
            ]))
        case .cloudMissing:
            choose(localCopy, others: [], why: "the device synced this save before but the cloud has no copy now; the device's save is the only one", otherReason: "")
            outcome.questions.append(question(.cloudMissing, title, local.slot, "The cloud copy of slot \(local.slot) is gone though \(device.id) synced it before", ["the device's save is used; check the cloud folders in the snapshot are complete"]))
        case .cloudUnreadable:
            if !local.fingerprint.isEmpty { choose(localCopy, others: [], why: "the cloud copy cannot be read, so the device's save is used", otherReason: "") }
            outcome.questions.append(question(.cloudUnreadable, title, local.slot, "A cloud copy of slot \(local.slot) cannot be read", unreadable.map { "\($0.path): \($0.state.explanation)" }))
        }
    }

    private func cloudFiles(title: String, slot: Int, profile: PlayerProfile?) -> (all: [(cloud: ManifestCloud, stem: String, file: CloudSaveFile)], readable: [(cloud: ManifestCloud, stem: String, file: CloudSaveFile)]) {
        var stems: [String] = []
        if let person = profile?.onlinePerson { stems.append(PlayerProfiles.cloudStem(person: person)) }
        stems.append(CloudFolders.slotStem(slot))
        var all: [(cloud: ManifestCloud, stem: String, file: CloudSaveFile)] = []
        for stem in stems { for folder in cloud.clouds(for: device) { if let file = cloud.file(folder, title: title, stem: stem) { all.append((folder, stem, file)) } } }
        let readable = all.filter(\.file.isReadable).enumerated().sorted { left, right in
            let l = stems.firstIndex(of: left.element.stem) ?? 0, r = stems.firstIndex(of: right.element.stem) ?? 0
            if l != r { return l < r }
            let ls = left.element.file.saved ?? .distantPast, rs = right.element.file.saved ?? .distantPast
            return ls != rs ? ls > rs : left.offset < right.offset
        }.map(\.element)
        return (all, readable)
    }

    private func copy(of slot: LocalSlot, scan: BaseScan, verdict: SaveVerdict? = nil) -> SaveCopy {
        SaveCopy(origin: .device, source: device.id, slot: slot.slot, fingerprint: slot.fingerprint, folders: slot.folderPaths, cloudFile: nil, siblings: slot.siblings, verdict: verdict)
    }

    private func cloudCopy(_ found: (cloud: ManifestCloud, stem: String, file: CloudSaveFile), slot: LocalSlot, verdict: SaveVerdict?) -> SaveCopy {
        SaveCopy(origin: .cloud, source: found.cloud.id, slot: slot.slot, fingerprint: found.file.fingerprint, folders: [], cloudFile: found.file.path, siblings: slot.siblings.filter { $0.kind == .usersRegistry }, verdict: verdict)
    }

    private func question(_ kind: PlanQuestion.Kind, _ title: String, _ slot: Int, _ summary: String, _ details: [String]) -> PlanQuestion {
        PlanQuestion(kind: kind, person: nil, device: device.id, title: title, summary: summary, details: details)
    }

    private func stamp(_ date: Date?) -> String {
        date.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown"
    }
}
