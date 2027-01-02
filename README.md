<p align="center">
  <img src="docs/images/icon.png" width="128" alt="">
</p>

<h1 align="center">Potoo</h1>

<p align="center">
  Your Switch and PSP games on iPhone, iPad and Mac, and friends to play them with.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#your-first-game">Your first game</a> ·
  <a href="#questions">Questions</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-home-dark.png">
    <img src="docs/images/mac-home.png" width="860" alt="Home on a Mac, with the games played last">
  </picture>
</p>

Potoo plays Switch, Switch 2 and PSP games you dumped from your own console. Switch games become native apps: a Mac you own does the slow part once for each game, and your devices download the result. PSP games need no such work, so the Mac only passes them on. The launcher, saves, friends and rooms are in the same app on all three.

- **Library.** Games, updates and add-on content in one place, with play time, mods, cheats and amiibo.
- **Rooms.** Friends join your room and play a Switch game's local wireless or online modes, or a PSP game's ad hoc mode, together from wherever they are.
- **Friends.** Chat, groups, and who is playing what. There is no account to make and no Potoo server behind it.
- **Players.** Several people can share one device, each with their own saves, favorites and friends.

Potoo is young. Some games don't start yet and some run with faults. It comes with no games, keys or firmware, and it can't get them for you.

<p align="center">
  <img src="docs/images/iphone-home.png" width="200" alt="Home on an iPhone">
  <img src="docs/images/iphone-library.png" width="200" alt="The library on an iPhone">
  <img src="docs/images/iphone-play.png" width="200" alt="Choosing to play together on an iPhone">
  <img src="docs/images/iphone-chat.png" width="200" alt="A chat with a friend on an iPhone">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/ipad-activity-dark.png">
    <img src="docs/images/ipad-activity.png" width="560" alt="What friends are playing and posting, on an iPad">
  </picture>
</p>

## What you need

| To | You need |
|---|---|
| Play on a Mac | Apple silicon, macOS 26 |
| Play on an iPhone | A17 Pro chip or later (iPhone 15 Pro and up), iOS 26.1 |
| Play on an iPad | M1 chip or later, iPadOS 26.1 |
| Prepare games | A Mac with Apple silicon and macOS 26.6 or later. Switch games also need Xcode 27 or later (games are tested with 27.2) and tens of gigabytes free for each big one |

The Mac that prepares games is called a build host. It can be the Mac you play on, and it can belong to a friend who lets you use it. Without one, an iPhone or iPad has nothing to download games from.

## Install

### Mac

Download `Potoo.dmg` from the [latest release](../../releases/latest), open it and drag Potoo into Applications.

The app isn't signed with an Apple developer certificate, so macOS refuses to open it the first time. You allow it once:

1. Open Potoo and click Done in the warning, not Move to Trash.
2. Open System Settings › Privacy & Security, scroll down to the line about Potoo and click Open Anyway.
3. Confirm with your password or Touch ID.

After that Potoo updates itself: it looks for a new version once a day, or as often as you choose in Settings › General, and asks before it installs one. This only works from the Applications folder, not from the opened disk image.

With a paid Apple developer account you can sign the app again with your own team and an iCloud container, or [build it yourself](#building-it-yourself) that way, and your saves sync through iCloud. Potoo reads the container from its signature. Such a copy doesn't update itself, so sign or build each new version again. To send updates to your own copies, put your own `SUFeedURL` and `SUPublicEDKey` into `Info.plist` before you sign; [Sparkle's guide](https://sparkle-project.org/documentation/publishing/) explains the feed, which has to be on https and signed.

If you'd rather not trust a download, [build it yourself](#building-it-yourself).

### iPhone and iPad

Potoo isn't in the App Store, so a sideloading app signs it with your own Apple Account and installs it.

1. Set up [SideStore](https://sidestore.io), [AltStore Classic](https://altstore.io) or Feather by its own instructions.
2. In SideStore or AltStore, add this source and install Potoo from it. Updates then show up there too.

   ```
   https://github.com/potoo-app/potoo/releases/latest/download/altstore.json
   ```

   In Feather, import `Potoo.ipa` from the [latest release](../../releases/latest).
3. Open Potoo and go to Me › Settings › Game Signing. Potoo signs each game with the certificate it was installed with, and this page gets it from the sideloading app.

A free Apple Account works, with Apple's limits: the app has to be refreshed every seven days, and some big games need more memory than a free account may ask for.

Sideloadly keeps the certificate it makes to itself, so games won't start on a copy it installed, unless you give it a `.p12` certificate of your own and import the same file in Potoo.

## Your first game

A setup guide opens the first time you start Potoo and takes you through this step by step. Any step can wait, and Show Setup Guide in Settings (in the Potoo menu on a Mac) brings the guide back.

**On the Mac that prepares games**

1. Choose Set Up as New, create your online identity and write down the recovery phrase it shows you.
2. Start the build host. Potoo downloads the newest engine and its tools, so this needs the internet the first time.
3. For Switch games, install Xcode if the guide asks for it, open it once, and add its Metal Toolchain in Xcode › Settings › Components.
4. Also for Switch games, import `prod.keys` from your own console and choose the folder or `.zip` with its system software. PSP games need neither.
5. Add the folder with your dumps: NSP, XCI or NUP for Switch, and ISO, CSO, CHD or PBP for PSP, with PKG for games, updates and add-ons. What a PSP added to a game itself lies in the game's folder on its memory stick (`PSP/GAME/ULUS10041`); compress that folder to a ZIP and add it the same way. Potoo only reads them.

**On the device you want to play on**

1. If it isn't that Mac, choose Use the Identity from Another Device. It shows a code; on the Mac, open Me › Devices and Hosts › Add Device and scan it or paste its link.
2. In Library, pick a game under Available from your Mac and choose Get. Preparing a Switch game can take from minutes to hours the first time, and you can close the app meanwhile. A PSP game is ready as soon as it has downloaded. An iPhone or iPad can also add PSP games from their files, without a Mac: Add Game from Files… is at the end of Library. It downloads the emulator for the first one, so set up Game Signing before.
3. Press Play. A controller works best.

## Build host

A build host turns your dumps into games your devices can download. It is part of Potoo for Mac and runs in the background, also while Potoo is closed. The Mac has to be on and awake while it prepares a game or sends one.

**Set it up.** The setup guide does this, or open Me › Devices and Hosts › Build Hosts › This Mac as a Build Host and click Start. If macOS asks, allow Potoo in System Settings › General › Login Items & Extensions. That page is also where you:

- add or remove the folders with your dumps, and choose where finished builds go. An external drive works, and Apple's APFS format suits it best;
- choose the version of each engine, and see what the Mac still needs, such as Xcode or your console files;
- see what it is doing, with Show Jobs and Builds.

**On a Mac nobody plays on.** `Potoo-Build-Host.dmg` in the [latest release](../../releases/latest) has only the build host: no games, players or online identity, just the page described above. It needs the same Mac as in the table under [What you need](#what-you-need), and macOS asks about it once, [as with Potoo](#mac). It updates itself the same way. Open Potoo Build Host, click Start and add your folders. Then add its friend code in Potoo on each of your devices, under Build Hosts › Add Build Host, and allow them under People on the host's page. A Mac can have both apps; each has its own host and its own files.

**Use a friend's Mac.** Your friend installs Potoo or Potoo Build Host on their Mac and starts the build host the same way. You need nothing but its friend code.

**Let friends use yours.** Send them the friend code from the build host's page. They open Build Hosts › Add Build Host and enter it, and their request appears on your page under People. Nobody gets anything until you click Allow, and you can remove a person again there.

**Stop it.** Stop keeps everything, and Start goes on with the jobs that weren't finished.

**Remove it.** Click Remove on the same page. This deletes the engines and tools Potoo downloaded, the host's settings and its identity, and it leaves the build hosts of the people who use it. Someone who is offline at that moment isn't told and can remove it from their own list. Finished builds stay unless you tick the box to delete them. Your dumps and the games you play on that Mac are never touched, and neither is Xcode. Potoo Build Host then quits, with nothing left but the app and any builds you kept.

## Playing together

Add a friend with a friend code or a link, open a game and choose Play Together. Friends see your room and join with one tap, or you make it invite only. One player's device hosts the room, best a Mac, since an iPhone or iPad has to keep Potoo in front.

## Saves

Each player has their own save for each game. Potoo keeps a backup after each session, and you can import saves from another app or emulator.

A player with an online identity can sync saves between devices through a folder. In Settings › Saves on an iPhone or iPad, or Settings › Storage on a Mac, choose Folder and pick the same folder on each device, in iCloud Drive or in any sync app that lets other apps open its folders. When two devices both have new progress, Potoo asks which save to continue and keeps the other as a backup. Until you choose a folder, saves stay on the device you play on.

A copy you build yourself with a paid Apple developer account can also sync through iCloud storage of its own, with nothing to pick. Apple ties that storage to the account that signs the app, so the downloads here don't have it.

To keep a copy of your saves somewhere else, export them in the same place in Settings. That makes one file, and Import Save reads it back on any device with Potoo. On an iPhone or iPad, deleting the app deletes its saves, so export them first.

## What Potoo connects to

Potoo has no server and collects nothing. It does use public services run by others:

- Devices and friends connect directly when they can, and through public [iroh](https://www.iroh.computer) relays when they can't. Chats, transfers and rooms are end-to-end encrypted, so a relay sees only that two addresses talk.
- Small signed records that help friends find each other go to public Nostr and pkarr servers and the BitTorrent DHT. A room you make public is listed there for anyone to see.
- Covers and names of Switch games come from Nintendo's site and nlib.cc, and their cheats and the amiibo list from projects on GitHub. A PSP game brings its own name and picture, and you add its cheats yourself.
- The Mac apps ask GitHub once a day whether there is a new version, and a build host asks there for newer engines. In Settings › General, in Potoo as in Potoo Build Host, you can make each weekly or only when you ask.
- A build host downloads its engines and tools from GitHub, Python's package index and conda-forge.

You can change the relays and servers under Network in Potoo's settings.

## Questions

**Does it need a jailbreak or JIT?** No. Switch games are compiled ahead of time on the Mac. PSP games run in an emulator, which does without JIT on iPhone and iPad.

**Can I prepare games without a Mac?** PSP games, yes: an iPhone or iPad adds them from their files. Switch games, no, because their compilers are Apple's. A friend's Mac can do it for you.

**A game doesn't start or looks wrong.** Check that Potoo and its engine are up to date, then [open an issue](../../issues) with the game's version, your device and the engine shown on the game's page.

**Where do I get games or keys?** From your own console. Please don't ask for them in the issues.

## Uninstall

### Mac

macOS deletes only the app when you move it to the Trash. Games, saves and the build host's files stay behind, so let Potoo remove them first:

1. Export the saves you want to keep, in Settings › Storage. If this is your only device, make sure you have your recovery phrase.
2. On the same page, click Remove Potoo Data from This Mac. It shows how much there is, removes the build host too, and quits Potoo.
3. Move Potoo to the Trash.

Your dumps, saves you exported or sync with a folder, the screenshots in Pictures › Potoo and anything in iCloud stay.

If the app is already gone, install it again and start with step 1.

**Potoo Build Host** has a single step before the Trash: click Remove on its page. Potoo Build Host quits when it is done. If you use both apps, remove each one in its own window.

### iPhone and iPad

Export your saves first, then delete Potoo from the Home Screen. That deletes its games, saves and settings. iOS can keep the key of your online identity after an app is deleted. If you install Potoo again, it deletes that key and starts from the beginning.

## Building it yourself

To build Potoo itself you need [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Xcode 26.6, or 27.3 or later; its code doesn't compile correctly with 27.0 to 27.2. Preparing games is a separate matter and takes Xcode 27 or later, as listed [above](#what-you-need). Xcode 27.3 does both.

1. To run it on an iPhone or iPad, copy `App/Config/Local.xcconfig.example` to `App/Config/Local.xcconfig` and fill in your signing team.
2. Run `cd App && xcodegen generate`, open `Potoo.xcodeproj` and build the `Potoo` scheme.

[docs/architecture.md](docs/architecture.md) explains how the parts fit together.

## Credits and license

Switch games run on [our fork](https://github.com/potoo-app/nxnative) of [nxnative](https://github.com/seedds/nxnative), and on a Mac also on [MacNativeGames](https://github.com/ly05010419/MacNativeGames) and [S2Arm](https://github.com/jhaizhou-ops/S2Arm). PSP games run on [PPSSPP](https://github.com/hrydgard/ppsspp), which [psp-engine](https://github.com/potoo-app/psp-engine) builds for Potoo. Friends, chat and rooms run on [Burrow](https://github.com/potoo-app/burrow). The app's Licenses page lists every open source project inside.

Potoo is licensed under [AGPL-3.0-or-later](LICENSE). It isn't affiliated with Nintendo or Sony. The games in the screenshots are made up.
