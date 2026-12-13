import Foundation

struct DeviceInput: Sendable {
    var device: ManifestDevice
    var order: Int
    var files: DeviceFiles
    var preferences: DevicePreferences
    var library: OldLibrary
    var profiles: [PlayerProfile]
    var scans: [TitleScan]
}

struct SlotUse: Hashable, Sendable {
    var device: String
    var slot: Int
    var profile: String?
    var person: String?
}

struct AssembledSaves: Sendable {
    var byPerson: [String: [SavePlan]] = [:]
    var unassigned: [SavePlan] = []
    var questions: [PlanQuestion] = []
    var slotUses: [SlotUse] = []
    var hashCheck = HashCheck(slotsWithBaseline: 0, hashEqualsBaseline: 0)
}

private struct SlotRecord {
    var person: String?
    var device: String
    var deviceOrder: Int
    var title: String
    var slot: Int
    var profile: PlayerProfile?
    var outcome: SlotOutcome
    var backups: [KeptBackup]
    var nickname: String?
}

struct SaveAssembly {
    let snapshot: Snapshot
    let inputs: [DeviceInput]
    let resolver: PersonResolver

    func assemble() -> AssembledSaves {
        var result = AssembledSaves()
        let cloud = CloudFolders(snapshot: snapshot)
        var records: [SlotRecord] = []
        var claimed = Set<CloudFileKey>()
        var reportedProfiles = Set<String>()
        for input in inputs {
            for scan in input.scans {
                let resolverForDevice = SlotResolver(snapshot: snapshot, cloud: cloud, device: input.device, deviceOrder: input.order)
                for slot in DeviceSaveScanner.slots {
                    let entries = ordered(scan).compactMap { base in base.slots.first { $0.slot == slot }.map { (scan: base, slot: $0) } }
                    guard !entries.isEmpty else { continue }
                    if let first = entries.first(where: { !$0.slot.fingerprint.isEmpty }), let baseline = first.slot.baseline {
                        result.hashCheck.slotsWithBaseline += 1
                        if first.slot.fingerprint.hash == baseline { result.hashCheck.hashEqualsBaseline += 1 }
                    }
                    let profile = input.profiles.first { $0.slot == slot }
                    var outcome = resolverForDevice.resolve(title: scan.title, profile: profile, slots: entries)
                    claimed.formUnion(outcome.claimedCloudFiles)
                    let person = person(of: profile, slot: slot, input: input, title: scan.title, outcome: &outcome, reported: &reportedProfiles)
                    let nickname = entries.compactMap(\.slot.nickname).first
                    if let profile, let nickname, !profile.name.isEmpty, profile.name != nickname {
                        outcome.questions.append(PlanQuestion(kind: .slotReused, person: person, device: input.device.id, title: scan.title, summary: "Slot \(slot) of this game was \"\(nickname)\" when the game last ran, but the player in that slot on \(input.device.id) is now \"\(profile.name)\"", details: ["the save may belong to an earlier player whose slot was reused"]))
                    }
                    let backups = entries.flatMap(\.slot.backups) + entries.flatMap { entry in entry.scan.replacedCopies.map { KeptBackup(device: input.device.id, slot: 1, path: $0, side: "replaced", hasDeviceSave: false) } }.filter { _ in slot == 1 }
                    records.append(SlotRecord(person: person, device: input.device.id, deviceOrder: input.order, title: scan.title, slot: slot, profile: profile, outcome: outcome, backups: backups, nickname: nickname))
                    result.slotUses.append(SlotUse(device: input.device.id, slot: slot, profile: profile?.id, person: person))
                }
            }
        }
        records += cloudOnlyRecords(cloud: cloud, claimed: claimed, questions: &result.questions)
        build(records, into: &result)
        return result
    }

    private func ordered(_ scan: TitleScan) -> [BaseScan] {
        guard let primary = scan.primary else { return scan.bases }
        return [primary] + scan.bases.filter { $0.base != primary.base }
    }

    private func person(of profile: PlayerProfile?, slot: Int, input: DeviceInput, title: String, outcome: inout SlotOutcome, reported: inout Set<String>) -> String? {
        guard let profile else {
            outcome.questions.append(PlanQuestion(kind: .slotWithoutProfile, person: nil, device: input.device.id, title: title, summary: "A save for slot \(slot) on \(input.device.id) has no player in the old player list (a removed player, or a list that was not pulled)", details: []))
            return nil
        }
        switch resolver.resolve(profile, on: input.device) {
        case .person(let id, _):
            return id
        case .unknown(let message):
            if reported.insert("\(input.device.id)/\(profile.id)").inserted {
                outcome.questions.append(PlanQuestion(kind: .profileNotTiedToPerson, person: nil, device: input.device.id, title: nil, summary: "Player \"\(profile.id)\" on \(input.device.id) cannot be tied to a person", details: [message, "add \"profiles\": {\"\(profile.id)\": \"<person id>\"} to that device in manifest.json"]))
            }
            return nil
        case .disagrees(let person, let owner):
            if reported.insert("\(input.device.id)/\(profile.id)").inserted {
                outcome.questions.append(PlanQuestion(kind: .profileDisagreesWithDevice, person: person, device: input.device.id, title: nil, summary: "Player \"\(profile.id)\" on \(input.device.id) is online as \(person), but the device is owned by \(owner)", details: ["its saves are planned for \(person)"]))
            }
            return person
        }
    }

    private func cloudOnlyRecords(cloud: CloudFolders, claimed: Set<CloudFileKey>, questions: inout [PlanQuestion]) -> [SlotRecord] {
        var records: [SlotRecord] = []
        let stems = snapshot.manifest.people.flatMap { person in person.burrowPeople.map { (PlayerProfiles.cloudStem(person: $0), person.id) } }
        for folder in snapshot.manifest.cloud {
            for title in cloud.titles(in: folder) {
                for stem in cloud.stems(in: folder, title: title) where !claimed.contains(CloudFileKey(cloud: folder.id, title: title, name: stem)) {
                    guard let file = cloud.file(folder, title: title, stem: stem) else { continue }
                    var person: String?
                    if stem.hasPrefix("p_") { person = stems.first { $0.0 == stem }?.1 } else if let owner = folder.owner { person = owner }
                    guard let person else {
                        questions.append(PlanQuestion(kind: stem.hasPrefix("p_") ? .cloudFileWithoutPlayer : .cloudFileWithoutOwner, person: nil, device: nil, title: title, summary: "Cloud file \(file.path) belongs to nobody the manifest knows", details: ["add the person's Burrow id to \"burrowPeople\", or an \"owner\" to the cloud folder"]))
                        continue
                    }
                    let slot = stem.hasPrefix("save_user") ? Int(stem.dropFirst("save_user".count)) ?? 1 : 1
                    let copy = SaveCopy(origin: .cloud, source: folder.id, slot: slot, fingerprint: file.fingerprint, folders: [], cloudFile: file.path, siblings: [], verdict: nil)
                    var outcome = SlotOutcome()
                    if file.isReadable {
                        outcome.candidate = SlotCandidate(copy: copy, ancestor: nil, deviceOrder: Int.max)
                        outcome.reasons.append("only found in the cloud: no pulled device holds a local save for it")
                    } else {
                        outcome.questions.append(PlanQuestion(kind: .cloudUnreadable, person: person, device: nil, title: title, summary: "Cloud file \(file.path) cannot be read", details: ["\(file.path): \(file.state.explanation)"]))
                    }
                    records.append(SlotRecord(person: person, device: "", deviceOrder: Int.max, title: title, slot: slot, profile: nil, outcome: outcome, backups: [], nickname: nil))
                }
            }
        }
        return records
    }

    private func build(_ records: [SlotRecord], into result: inout AssembledSaves) {
        var groups: [String: [SlotRecord]] = [:]
        var order: [String] = []
        for record in records {
            let key = record.person.map { "\($0)/\(record.title)" } ?? "?/\(record.device)/\(record.title)/\(record.slot)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(record)
        }
        for key in order {
            let group = groups[key]!
            let (plan, questions) = plan(for: group)
            result.questions += questions
            if let person = group[0].person { result.byPerson[person, default: []].append(plan) } else { result.unassigned.append(plan) }
        }
    }

    private func plan(for group: [SlotRecord]) -> (SavePlan, [PlanQuestion]) {
        let person = group[0].person
        let title = group[0].title
        var questions = group.flatMap(\.outcome.questions).map { question -> PlanQuestion in
            var question = question
            question.person = question.person ?? person
            return question
        }
        var alternatives = group.flatMap(\.outcome.alternatives)
        let reasons = group.flatMap(\.outcome.reasons)
        var candidates = group.compactMap(\.outcome.candidate)
        let ancestors = Set(candidates.compactMap(\.ancestor))
        let superseded = candidates.filter { candidate in candidate.copy.fingerprint.hash.map(ancestors.contains) ?? false }
        for old in superseded where candidates.contains(where: { $0.ancestor == old.copy.fingerprint.hash && $0.copy.fingerprint.hash != old.copy.fingerprint.hash }) {
            alternatives.append(SaveAlternative(copy: old.copy, reason: "an older version of the chosen save: the chosen device's last sync is exactly this state"))
            candidates.removeAll { $0.copy == old.copy }
        }
        var distinct: [SlotCandidate] = []
        for candidate in candidates.sorted(by: { ($0.deviceOrder, $0.copy.origin == .device ? 0 : 1) < ($1.deviceOrder, $1.copy.origin == .device ? 0 : 1) }) {
            if distinct.contains(where: { $0.copy.fingerprint.hash == candidate.copy.fingerprint.hash }) { continue }
            distinct.append(candidate)
        }
        distinct.sort { ($0.copy.fingerprint.saved ?? .distantPast) > ($1.copy.fingerprint.saved ?? .distantPast) }
        let chosen = distinct.first
        if distinct.count > 1 {
            for other in distinct.dropFirst() { alternatives.append(SaveAlternative(copy: other.copy, reason: "a different save of the same game for the same person, older than the one chosen")) }
            questions.append(PlanQuestion(kind: .twoCandidateSaves, person: person, device: nil, title: title, summary: "Two different saves of this game for \(person ?? "the same player")", details: distinct.map { "\($0.copy.origin.rawValue) \($0.copy.source) slot \($0.copy.slot): newest file \($0.copy.fingerprint.saved.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown"), hash \($0.copy.fingerprint.hash ?? "-")" } + ["default pick: the newest"]))
        }
        var seen = Set<String>()
        alternatives = alternatives.filter { alternative in
            let copy = alternative.copy
            guard copy.fingerprint.hash != chosen?.copy.fingerprint.hash else { return false }
            return seen.insert("\(copy.origin.rawValue)/\(copy.source)/\(copy.fingerprint.hash ?? "-")/\(copy.cloudFile ?? copy.folders.joined(separator: ","))").inserted
        }
        let first = group.first { $0.outcome.candidate?.copy == chosen?.copy } ?? group[0]
        let player = PlayerRef(device: first.device, profile: first.profile?.id, profileName: first.profile?.name, slot: first.slot, nickname: first.nickname)
        let gameName = inputs.lazy.compactMap { $0.library.game(title) }.map { $0.customName.isEmpty ? $0.name : $0.customName }.first
        let backups = group.flatMap(\.backups)
        let verdict = cleanVerdict(person: person, title: title, devices: Set(group.map(\.device).filter { !$0.isEmpty }))
        return (SavePlan(title: title, gameName: gameName, person: person, player: player, chosen: chosen?.copy, alternatives: alternatives, backups: backups, clean: verdict, reasons: reasons), questions)
    }

    private func cleanVerdict(person: String?, title: String, devices: Set<String>) -> CleanVerdict {
        let owned = inputs.filter { devices.contains($0.device.id) || ($0.device.owner != nil && $0.device.owner == person) }
        var proof: [String] = [], unknown: [String] = []
        for input in owned {
            let verdict = CleanEvidence.read(files: input.files, title: title, library: input.library).verdict
            proof += verdict.status == .notClean ? verdict.reasons.map { "\(input.device.id): \($0)" } : []
            unknown += verdict.status == .cannotTell ? verdict.reasons.map { "\(input.device.id): \($0)" } : []
        }
        if !proof.isEmpty { return CleanVerdict(status: .notClean, reasons: proof + unknown) }
        return unknown.isEmpty ? .clean : CleanVerdict(status: .cannotTell, reasons: unknown)
    }
}
