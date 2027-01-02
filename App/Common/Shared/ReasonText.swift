import BurrowCore
import PotooInterface
import SwiftUI

extension Reason {
    var message: LocalizedStringResource {
        switch code {
        case Reason.offline.code:
            switch (details["sources"], details["kept"].flatMap(TimeInterval.init)) {
            case (let sources?, let kept?):
                "Potoo couldn’t reach \(sources). The cheats it kept from \(Date(timeIntervalSince1970: kept).formatted(date: .abbreviated, time: .omitted)) are still here. Try again later."
            case (let sources?, nil): "Potoo couldn’t reach \(sources), so it has no cheats from there yet. Try again later."
            default: "You’re offline. Try again when you’re connected."
            }
        case Reason.notEnoughSpace.code:
            if let volume = details["volume"] { "There isn’t enough free space on “\(volume)”." } else { "There isn’t enough free space on this device." }
        case Reason.damagedFile.code where details["save"] != nil: "This save is damaged and can’t be used. Nothing was replaced."
        case Reason.damagedFile.code: "Some of the game’s files are damaged. Verifying the files fetches them again."
        case Reason.unreadableData.code:
            if let file = details["file"] {
                "Potoo can’t read “\(file)”, where it keeps this. The file was left as it is, and nothing was changed."
            } else {
                "Potoo can’t read something it saved earlier. It was left as it is, and nothing was changed."
            }
        case Reason.unknownHost.code: "This build host isn’t available to you anymore."
        case Reason.gameFileNeeded.code: "This game was added from files. Add them again on this device to install it."
        case Reason.gameFileUnknown.code: "“\(details["file"] ?? "")” isn’t a game that Potoo can play on this device."
        case Reason.gameFilesApart.code: "“\(details["file"] ?? "")” belongs to another game. Add one game at a time."
        case Reason.gameFileNeedsGame.code: "“\(details["file"] ?? "")” is an update or an add-on. Add the game first, or choose both together."
        case Reason.noPlayChoice.code: "Choose a version of this game first."
        case Reason.notInstalled.code: "This game isn’t on this device."
        case Reason.noFallback.code: "There’s no earlier version to go back to."
        case Reason.firstLaunchFailed.code: "The new version didn’t start, so the earlier one is back."
        case Reason.signingCertificateNeeded.code: "This device needs your development certificate before games can start. Import it in Settings, under Game Signing."
        case Reason.signingCertificateExpired.code: "The certificate this device signs games with has expired. Import the new one in Settings, under Game Signing."
        case Reason.signingCertificateForAnotherApp.code: "That certificate isn’t one this copy of Potoo was installed with, so this device won’t run games signed with it. Import the certificate that signed Potoo."
        case Reason.signingCertificateUnreadable.code: "That file doesn’t hold a certificate with its private key. Export both together as a .p12 file."
        case Reason.signingPasswordWrong.code: "That password doesn’t open this certificate file."
        case Reason.signingFailed.code: "This device couldn’t sign the game, or didn’t accept its signature. Check the certificate in Settings, under Game Signing."
        case Reason.buildFailed.code: "The build host couldn’t prepare this game."
        case Reason.engineNotSetUp.code: "No engine on the build host is ready yet, so it can’t build games."
        case Reason.engineOff.code: "\(details["engine"] ?? "") is off."
        case Reason.gameFileNotRead.code: "The build host is still reading these files."
        case Reason.gameFolderUnreadable.code: "The build host can’t open this folder: \(details["error"] ?? "")"
        case Reason.engineVersionMissing.code: "This Mac can’t get version \(details["commit"] ?? "") of the game engine. It keeps trying."
        case Reason.engineVersionNotOffered.code: "The build host no longer offers that version of the engine. Choose another one."
        case Reason.noEngineForDevice.code: "The build host has no engine that makes this version for this device."
        case Reason.engineNeedsNewerSystem.code: "The build host’s engine needs version \(details["version"] ?? "") or later of this device’s system."
        case Reason.engineNeedsNewerChip.code: "This device’s chip can’t run games made with the build host’s engine."
        case Reason.noCompiler.code:
            if let version = details["version"] {
                "The build host’s Mac needs Xcode \(version) or later with its Metal Toolchain, in its Applications folder."
            } else {
                "The build host’s Mac needs Xcode with its Metal Toolchain, in its Applications folder."
            }
        case Reason.engineNotForHost.code: "This engine doesn’t build games on this kind of computer."
        case Reason.launchFailed.code: "The game couldn’t start."
        case Reason.engineTooOld.code: "This copy of the game is too old to keep each player’s save apart. Update the game, then play."
        case Reason.engineTooOldForRooms.code: "This copy of the game is too old for rooms. Update the game, then join again."
        case Reason.engineTooOldForCalls.code: "This copy of the game can’t share its sound with your microphone, so you can only listen while it runs. Update the game to talk."
        case Reason.engineTooOldToShare.code: "This copy of the game is too old to be shown to others. Update the game, then share it."
        case Reason.engineTooOldForGuests.code: "This copy of the game is too old for friends to play along from their devices. Update the game, then try again."
        case Reason.microphoneNotAllowed.code: "Potoo can’t use the microphone. Turn it on for Potoo in your device’s settings."
        case Reason.microphoneSilent.code: "The microphone gave no sound. Try again."
        case Reason.connectionTestNotAccepted.code: "Nobody accepted the test. Potoo has to be open and up to date on the other device."
        case Reason.screenRecordingNotAllowed.code: "Potoo can’t record the game’s window. Allow Potoo under Screen & System Audio Recording in System Settings, then open Potoo again."
        case Reason.callDropped.code: "The connection to the call was lost."
        case Reason.callFull.code: "This call is full."
        case Reason.playingElsewhere.code: "You’re playing this game on another device."
        case Reason.noOnlineIdentity.code: "This needs an online identity."
        case Reason.gamesLocationDisconnected.code: "Connect “\(details["volume"] ?? "")” to play the games kept on it."
        case Reason.gamesLocationInside.code: "Games can’t move into the folder they’re already in."
        case Reason.gamesFolderTaken.code: "“\(details["folder"] ?? "")” already exists and has files in it. Choose another folder."
        case Reason.hostNotStarted.code: "macOS didn’t start the build host. Restart this Mac, then start the build host again."
        case Reason.buildsFolderInUse.code: "Another build host is using “\(details["folder"] ?? "")”. Stop it, or choose another builds folder."
        case Reason.gamesLocationNoHardLinks.code: "“\(details["volume"] ?? "")” can’t hold games. Its format doesn’t support hard links, which Potoo uses to store each file once. Choose a drive formatted as APFS or Mac OS Extended."
        case Reason.tooManyPlayers.code: "This device already has 8 players, the most it can hold."
        case Reason.lastPlayer.code: "A device always keeps at least one player."
        case Reason.identityInUse.code: "Another player on this device already uses this online identity."
        case Reason.gameRunning.code: "Quit the game first."
        case Reason.previousGameEnding.code: "The last game hasn’t finished closing. Close Potoo completely, open it again, then play."
        case Reason.devicePasscodeNeeded.code: "Set a passcode or password on this device first."
        case Reason.keeperHasDevices.code: "This is your main device and you have other devices. Make another one your main device in Devices and Hosts first."
        case Reason.stillListed.code: "Signed out here, but your main device still lists this device. Remove it in Devices and Hosts there."
        case Reason.cloudUnavailable.code:
            switch details["step"] {
            case "download": "The saves didn’t arrive on this device. Check that it’s online and that iCloud or your sync app is running, then try again."
            case "read": "Potoo couldn’t read your synced saves just now. Try again in a moment."
            case "write": "Potoo couldn’t write to your synced saves just now. Try again in a moment."
            case "container": "Potoo’s iCloud folder isn’t there. Check that iCloud Drive is on for Potoo in your Apple Account settings."
            case "account": "Check that this device is signed in to iCloud and iCloud Drive is on. Until then, saves stay on this device."
            default: "Your synced saves can’t be reached right now, so saves stay on this device."
            }
        case Reason.saveICloudMissing.code: "This copy of Potoo has no iCloud storage of its own, so saves stay on this device. You can choose a folder in iCloud Drive instead."
        case Reason.saveFolderDisconnected.code: "Connect “\(details["volume"] ?? "")” to sync saves with the folder on it."
        case Reason.saveFolderMissing.code: "The folder for your saves isn’t there anymore, or Potoo can’t open it. Put it back, or choose it again."
        case Reason.saveFolderInUse.code: "Potoo keeps its own files in that folder. Choose another one for your saves."
        case Reason.saveFolderUnfit.code: "Saves can’t be kept safely in that folder. Choose another one, such as a folder in iCloud Drive."
        case Reason.notConsoleKeys.code: "No console keys were found in that file."
        case Reason.consoleKeysNeeded.code: "Import your console keys first."
        case Reason.consoleKeysTooOld.code: "This system software is newer than your console keys. Import newer keys, then try again."
        case Reason.notSystemSoftware.code: "No system software these keys can read was found there."
        case Reason.amiiboUnreadable.code: "Potoo can’t read your amiibo right now. If they’re in iCloud, check that this device is online."
        case Reason.cheatsUnreadable.code: "Potoo can’t read this game’s cheats right now. If they’re in iCloud, check that this device is online."
        case Reason.notAmiibo.code: "That file isn’t an amiibo."
        case Reason.cheatNameInvalid.code: "Give the cheat a name without brackets."
        case Reason.cheatNameTaken.code: "Another cheat of this game already has this name."
        case Reason.cheatCodeInvalid.code: details["line"] == "0" ? "Enter at least one line of code." : "Line \(details["line"] ?? "") isn’t code. Each line is made of 8-digit hexadecimal words, like \(details["example"] ?? "")."
        case Reason.noModFound.code: "No mod was found there. A mod is a folder with a romfs or exefs folder inside, or a .zip file of one."
        case Reason.noPSPModFound.code: "No mod was found there. A mod for a PSP game is a texture pack, which is a folder with a textures.ini file inside, or a patch for its disc: one .ppf or .xdelta file. Either can be in a .zip file."
        case Reason.archiveUnreadable.code: "That file couldn’t be opened. Only .zip archives work here. Expand other archives first, then add the folder."
        case Reason.archiveDamaged.code: "That .zip file is damaged or incomplete. If it’s still downloading, wait until it’s done, then try again."
        case Reason.modForAnotherGame.code: "“\(details["mod"] ?? "")” is made for another game."
        case Reason.modConflict.code: "“\(details["mod"] ?? "")” and “\(details["with"] ?? "")” both replace \(details["file"] ?? ""), so they can’t be on together. Turn one of them off first."
        case Reason.modDoesNotFit.code: "This mod is made for another version of this game."
        case Reason.modPartUnsupported.code: "This mod brings code of its own, which Potoo can’t load yet."
        case Reason.saveHeldByMod.code: "A mod is still in the middle of something with the save on this device, so the newer synced one isn’t taken now. Play here without syncing?"
        case Reason.modNotInRooms.code: "“\(details["mod"] ?? "")” can’t be used in a room. Turn it off to join, or play without the room."
        case Reason.modNameTaken.code: "Another mod named “\(details["mod"] ?? "")” is already on this device. Rename or delete it, then get this one again."
        case Reason.unknownMod.code: "This mod is no longer on this device."
        case Reason.modNotDownloaded.code: "This mod’s files changed or are missing. Turn it off and on again."
        case Reason.valueInvalid.code: "That isn’t a number this kind of value can hold."
        case Reason.tooManyPlaces.code: "Too many places are left to compare. Narrow down with the number’s new value first."
        case Reason.placeGone.code: "The game no longer uses this place."
        case Reason.sessionEnded.code: "The game is no longer running."
        case Reason.roomClosed.code: "This room has closed."
        case Reason.roomFull.code: "This room is full."
        case Reason.roomNotAllowed.code: "You can’t join this room."
        case Reason.roomUnreachable.code: "The room’s host can’t be reached."
        case Reason.inviteExpired.code: "This invitation has expired."
        case Reason.buildMismatch.code: (RoomCompatibility.Part(rawValue: details["part"] ?? "") ?? .gameVersion).message
        case Reason.needsNewerApp.code, Reason.unknownEngine.code, Reason.unknownWorkshopKind.code: "This needs a newer version of Potoo."
        case Reason.unsupported.code, Reason.missingCapability.code: "This device can’t do that."
        case Reason.malformed.code: "That doesn’t look like a valid link."
        case Reason.hostingRoom.code: "You already have a room open. Close it before you join or create another one."
        case Reason.notHost.code: "Only the room’s host can do that."
        case Reason.notFound.code: "It isn’t there anymore."
        case Reason.tooLarge.code: "That’s too large to send."
        case Reason.invalidName.code: "Enter a name that isn’t empty or too long."
        case Reason.cloudChanged.code: "Your save just changed. Try again."
        case Reason.settingValueInvalid.code: "This setting can’t take that value."
        case Reason.hostPlaying.code: "Someone is playing a game on the build host’s Mac. Your game goes on by itself when they finish."
        case Reason.busy.code: "Something else is still in progress. Try again in a moment."
        case Reason.cancelled.code, Reason.unexpected.code, Reason.encodingFailed.code, Reason.alreadyRegistered.code, Reason.publicConsentRequired.code,
             Reason.roomServerNotRunning.code, Reason.settingLayerNotAllowed.code, Reason.settingGlobalOnly.code: "Something went wrong."
        default: "Something went wrong."
        }
    }
}

extension View {
    func failureAlert(_ failure: Binding<Reason?>) -> some View {
        question(failure, style: .alert) { reason in
            ChoiceList.failure(reason)
        }
    }
}

extension ChoiceList {
    /// What went wrong in the player's words, and below it in those of the system or program that failed.
    static func failure(_ reason: Reason, choices: [Choice] = []) -> ChoiceList {
        failure(String(localized: reason.message), error: reason.details["error"], choices: choices)
    }

    static func failure(_ error: BurrowError) -> ChoiceList {
        failure(String(localized: error.message), error: error.raw)
    }

    private static func failure(_ message: String, error: String?, choices: [Choice] = []) -> ChoiceList {
        guard let error, !error.isEmpty, !message.contains(error) else { return failure(Text(message), choices: choices) }
        return failure(Text(verbatim: "\(message)\n\n\(error)"), choices: choices + [.copyError(error)])
    }

    static func failure(_ message: Text, choices: [Choice] = []) -> ChoiceList {
        ChoiceList(id: "failure", title: Text("Couldn’t Finish"), message: message, choices: choices, startsOnCancel: true, cancelTitle: Text("OK"))
    }
}

extension BurrowError {
    var message: LocalizedStringResource {
        switch self {
        case .notFound: "No one was found with that code. Check the code, and that their device is online with Potoo open."
        case .finderUnreachable: "Potoo couldn’t ask every server that helps find people, so it can’t tell who has this code. Check your connection, VPN or proxy and try again."
        case .unreachable: "They couldn’t be reached. Check both devices’ connections and try again."
        case .invalid: "That code or link doesn’t look right."
        case .peerNeedsUpdate, .appNeedsUpdate: "This needs a newer version of Potoo."
        case .storageFull: "There isn’t enough free space on this device."
        default: "Check your connection and try again."
        }
    }
}

extension View {
    /// An alert attached under a sheet isn't shown on the Mac until the sheet closes, so the screen
    /// under one passes `covered: true`.
    func failureAlert(_ failure: BurrowError?, covered: Bool = false, clear: @escaping () -> Void) -> some View {
        question(covered ? nil : failure.map(ChoiceList.failure), style: .alert, close: clear)
    }
}

extension RoomCompatibility.Part {
    nonisolated var message: LocalizedStringResource {
        switch self {
        case .gameVersion: "Your version of the game doesn’t match the room’s."
        case .gameplayMods: "Your gameplay mods don’t match the room’s."
        case .roomProtocol: "Your Potoo plays together in a different way than the room’s. Update Potoo on both devices."
        }
    }
}

extension Choice {
    static func copyError(_ error: String) -> Choice {
        Choice(id: "copy-error", title: Text("Copy Error")) { Pasteboard.copy(error, sensitive: false) }
    }
}
