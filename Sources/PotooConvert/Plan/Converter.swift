import Foundation

public enum Converter {
    public static func plan(snapshotAt root: URL) throws -> ConversionPlan {
        let snapshot = try Snapshot.open(root)
        let log = NoteLog()
        let catalogue = EnvCatalogue.read(snapshot.catalogueFiles)
        if catalogue.isEmpty { log.add(SnapshotLayout.catalogueFolder, "no catalogue/*.tsv: settings outside a game's own list cannot be classified and are dropped") }
        if !Files.readsGuestNames { log.add("-", "guest names of colliding save files are not read on this platform, so the hash of a save that has such files can differ from the engine's") }
        let inputs = snapshot.manifest.devices.enumerated().map { order, device in load(device, order: order, snapshot: snapshot, log: log) }
        let resolver = PersonResolver(manifest: snapshot.manifest)
        let saves = SaveAssembly(snapshot: snapshot, inputs: inputs, resolver: resolver).assemble()
        var questions = missingVolumeQuestions(inputs) + saves.questions
        let reader = SettingsReader(snapshot: snapshot, catalogue: catalogue)
        let settings = inputs.map { ($0, reader.read($0)) }
        questions += settings.flatMap { entry in entry.1.questions.map { question in var question = question; question.person = question.person ?? entry.0.device.owner; return question } }
        questions += otherEngineQuestions(inputs, snapshot: snapshot)
        var people: [PersonPlan] = []
        for person in snapshot.manifest.people {
            let owned = inputs.filter { $0.device.owner == person.id }
            let play = PlayTimePlanner(timeZone: snapshot.timeZone(of: person.id)).plan(person: person.id, devices: owned.compactMap { input in PlayHistoryFile.read(input).map { (input.device.id, $0) } })
            questions += play.questions
            log.add(play.notes)
            people.append(PersonPlan(
                person: person.id, name: person.label, saves: saves.byPerson[person.id] ?? [],
                consoleUsers: ConsoleUsers.plan(for: person.id, inputs: inputs, uses: saves.slotUses, snapshot: snapshot),
                play: play.plan, settings: merged(settings.filter { $0.0.device.owner == person.id }.map(\.1)),
                library: LibraryPlanner(snapshot: snapshot).plan(for: owned)
            ))
        }
        let unowned = inputs.filter { $0.device.owner == nil }
        var unassignedPlay: [UnassignedPlay] = []
        for input in unowned {
            guard let records = PlayHistoryFile.read(input) else { continue }
            unassignedPlay.append(UnassignedPlay(device: input.device.id, titles: records.map(\.title), seconds: records.reduce(0) { $0 + $1.seconds }))
            questions.append(PlanQuestion(kind: .deviceWithoutOwner, person: nil, device: input.device.id, title: nil, summary: "\(input.device.id) has play history but no owner in the manifest, so its time is not planned for anyone", details: ["set \"owner\" for the device in manifest.json"]))
        }
        let devices = inputs.map { input in
            DevicePlan(id: input.device.id, kind: input.device.kind, owner: input.device.owner, titlesWithSaves: input.scans.map(\.title), playHistoryFound: PlayHistoryFile.read(input) != nil, libraryFound: !input.library.games.isEmpty, launcherListsFound: input.files.launcherTitles.count)
        }
        return ConversionPlan(
            format: ConversionPlan.currentFormat, devices: devices, people: people,
            unassigned: UnassignedPlan(saves: saves.unassigned, play: unassignedPlay, settings: merged(settings.filter { $0.0.device.owner == nil }.map(\.1))),
            questions: questions, notes: log.notes, hashCheck: saves.hashCheck
        )
    }

    private static func load(_ device: ManifestDevice, order: Int, snapshot: Snapshot, log: NoteLog) -> DeviceInput {
        let files = snapshot.files(of: device)
        let preferences = DevicePreferences.read(files, snapshot: snapshot)
        log.add(preferences.notes)
        var library = OldLibrary.empty
        if device.kind.isMac {
            let file = files.macSupport("NS Port Builder/library.json")
            if let read = OldLibrary.read(file) { library = read } else if Files.exists(file) { log.add(snapshot.relative(file), "library.json could not be read") }
        }
        let profiles = PlayerProfiles.read(preferences, kind: device.kind)
        let scanner = DeviceSaveScanner(snapshot: snapshot, files: files, preferences: preferences, library: library, log: log)
        return DeviceInput(device: device, order: order, files: files, preferences: preferences, library: library, profiles: profiles, scans: scanner.scan(), missingVolumes: scanner.missingVolumes())
    }

    private static func merged(_ settings: [DeviceSettings]) -> SettingsPlan {
        var games: [String: [SettingChoicePlan]] = [:]
        for entry in settings { for game in entry.perGame { games[game.title, default: []] += game.choices } }
        return SettingsPlan(
            appWide: settings.flatMap(\.appWide), perGame: games.keys.sorted().map { GameSettingsPlan(title: $0, choices: games[$0]!) },
            dropped: settings.flatMap(\.dropped)
        )
    }

    private static func missingVolumeQuestions(_ inputs: [DeviceInput]) -> [PlanQuestion] {
        inputs.flatMap { input in
            input.missingVolumes.keys.sorted().map { volume in
                let titles = input.missingVolumes[volume]!
                return PlanQuestion(
                    kind: .saveVolumeMissing, person: input.device.owner, device: input.device.id, title: nil,
                    summary: "\(volume) is not in the snapshot of \(input.device.id), so the saves the old app kept there are missing from this plan",
                    details: ["mount it on the Mac, then copy it again under devices/\(input.device.id)/root\(volume)"] + titles.map { "game \($0) names a save folder there" }
                )
            }
        }
    }

    private static func otherEngineQuestions(_ inputs: [DeviceInput], snapshot: Snapshot) -> [PlanQuestion] {
        inputs.filter { $0.device.kind.isMac }.compactMap { input in
            let found = ["nxkit", "MacNativeGames", "NX2Apple/s2arm-data"].filter { Files.isDirectory(input.files.macSupport($0)) && !Files.names(in: input.files.macSupport($0)).isEmpty }
            guard !found.isEmpty else { return nil }
            return PlanQuestion(kind: .otherEngineSave, person: input.device.owner, device: input.device.id, title: nil, summary: "Saves of other engines were found on \(input.device.id) and are not planned", details: found.map { "Library/Application Support/\($0)" })
        }
    }
}
