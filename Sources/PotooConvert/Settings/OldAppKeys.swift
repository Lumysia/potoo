import Foundation

enum OldKeyRole: Hashable, Sendable {
    case choice
    case saves
    case profile
    case machinery
    case workaround
    case diagnostic
    case state
    case hardware

    var dropReason: DropReason? {
        switch self {
        case .choice: nil
        case .saves, .profile: .handledElsewhere
        case .machinery: .oldAppMachinery
        case .workaround: .workaround
        case .diagnostic: .diagnostic
        case .state: .oldAppState
        case .hardware: .hardwareSpecific
        }
    }
}

struct OldKey: Sendable {
    var role: OldKeyRole
    var defaultValue: PlistValue?
}

enum OldAppKeys {
    enum Store: Sendable { case macLauncher, iosShell, iosStandard }

    static func role(of key: String, in store: Store) -> OldKey? {
        for (prefix, entry) in prefixes where key.hasPrefix(prefix) { return entry }
        switch store {
        case .macLauncher: return macLauncher[key]
        case .iosShell: return iosShell[key]
        case .iosStandard: return iosStandard[key]
        }
    }

    private static func choice(_ value: PlistValue? = nil) -> OldKey { OldKey(role: .choice, defaultValue: value) }

    private static func plain(_ role: OldKeyRole) -> OldKey { OldKey(role: role, defaultValue: nil) }

    private static let prefixes: [(String, OldKey)] = [
        ("saves.game.", plain(.saves)), ("saveTransfer.device.", plain(.saves)), ("mngSaveMigration.", plain(.saves)),
        ("defaultMacEngine.", plain(.machinery)), ("recordFrameTimes.", plain(.diagnostic)), ("shellCopiedRomFS/", plain(.state)),
        ("onboarding.", plain(.state)), ("p2p.", plain(.state)), ("NS", plain(.state)), ("Apple", plain(.state)), ("com.apple.", plain(.state)),
    ]

    private static let macLauncher: [String: OldKey] = {
        var table: [String: OldKey] = [
            "appLanguage": choice(.string("")), "controlLayout": choice(), "padMerge": choice(.bool(false)),
            "keyboardPlayerMode": choice(.string("default")), "stickDeadzones": choice(), "console.menuSwapAB": choice(.bool(false)),
            "consolePrompt": choice(.bool(true)), "consoleStartAtLaunch": choice(.bool(false)), "returnAfterPlay": choice(.bool(true)),
            "librarySort": choice(.string("recent")), "desktopLibraryFilter": choice(.string("owned")), "libraryFilter": choice(.string("owned")),
            "online.presence": choice(), "nextendo.presence": choice(), "personalDefaults": choice(),
            "gameDisplayUUID": plain(.hardware), "bcOnCPU": plain(.workaround),
            "saves.global": plain(.saves), "players.list": plain(.profile), "players.active": plain(.profile),
            "profiles.online": plain(.profile), "profiles.current": plain(.profile), "profiles.askAtLaunch": plain(.profile), "profiles.lynxIsCat": plain(.profile),
        ]
        for key in ["autoUpdateApp", "engineChannel", "autoUpdateRepo", "buildOutputDirectory", "buildTarget", "buildUpstream", "autoFetchCheats", "kwsSeparateRomfs",
                    "seenShadersOnly", "iosSeenShadersOnly", "savedKeysPath", "preflightAfterBuild", "notifyBuilds", "installDevice", "signingTeam", "exportIPA",
                    "exportOneGame", "exportFramework", "exportFrameworkUnsigned", "exportBundleID", "sendWhere", "driveFolder", "postBuildTransferMode"] {
            table[key] = plain(.machinery)
        }
        for key in ["engineID", "engineVersion", "enginePreviousID", "repoPath", "launcherXcodeApp", "depsExpanded", "macNativeGamesPath", "kidWithSwordPath", "noLagKartPath",
                    "s2armPath", "shellRoot", "shellRootPicked", "nxkitWorkRoot", "buildSeedRoot", "seedCompressionPromptDismissed", "refreshOfferedForEngine", "nxkitBuilds",
                    "nxkitFeedbackAsked", "homeButtonHintShown", "allowRefreshLinks"] {
            table[key] = plain(.state)
        }
        return table
    }()

    private static let iosShell: [String: OldKey] = [
        "performanceHUD": choice(), "showFPS": choice(), "audioMix": choice(.bool(false)), "padMerge": choice(.bool(false)), "padMap": choice(), "keyMap": choice(),
        "stickDeadzoneLeft": choice(.string("default")), "stickDeadzoneRight": choice(.string("default")), "rumbleGain": choice(.real(1)), "menuButton": choice(.string("dim")),
        "viewportCustom": choice(.bool(false)), "viewportScale": choice(.real(1)), "viewportX": choice(.real(0)), "viewportY": choice(.real(0)),
        "touchSize": choice(.string("medium")), "touchSizePortrait": choice(.string("medium")), "touchStick": choice(.string("corner")), "touchStickPortrait": choice(.string("corner")),
        "touchMode": choice(), "touchModePortrait": choice(), "touchLayout": choice(), "touchOrientationMigrated": plain(.state),
        "globalDataBookmark": plain(.hardware), "globalDataFolderName": plain(.hardware), "globalCloudSavesBookmark": plain(.hardware), "globalCloudSavesFolderName": plain(.hardware),
        "players.list": plain(.profile), "players.activeSlot": plain(.profile),
    ]

    private static let iosStandard: [String: OldKey] = [
        "ingame.friends.edge": choice(.bool(false)), "ingame.friends.height": choice(.real(0.2)), "DmPadLayout": choice(), "DmPadLayoutSplit": choice(), "DmMenuPosition": choice(),
        "online.presence": choice(), "nextendo.presence": choice(), "dm.amiibo.recent": plain(.state), "account.user": plain(.state), "prewarm.upload": plain(.state), "prewarm.uploadedDigest": plain(.state),
        "profiles.online": plain(.profile), "profiles.current": plain(.profile), "profiles.askAtLaunch": plain(.profile), "profiles.lynxIsCat": plain(.profile), "allowRefreshLinks": plain(.state),
    ]

    static func gameKey(_ key: String) -> OldKey? {
        switch key {
        case "padMap", "keyMap": choice()
        case "account.user": choice(.string("1"))
        case "cloudSaves.folder", "cloudSavesOff", "cloudSavesBookmark": plain(.saves)
        case "pickedDataBookmark": plain(.hardware)
        case "shell.lastPlayed", "shell.deletedBuild": plain(.state)
        default:
            if key.hasPrefix("controller.") { choice() }
            else if key.hasPrefix("nx2apple.") { plain(.state) }
            else { nil }
        }
    }

    static let launcherOnlyRows: [String: (defaultValue: String, allowed: [String])] = [
        "DM_FULLSCREEN": ("", ["", "0", "1"]),
        "MAC_GAME_MODE": ("0", ["0", "1"]),
    ]
}
