# Potoo

A game library, launcher and friends list in one app for iPhone, iPad and Mac. Games run natively, prepared by a build service on a computer you own and downloaded to your devices; friends, chat, invites and rooms work peer to peer with no account and no server of ours.

Potoo is at an early stage. There is no release to download yet, but the app and its build host can be built from this repository.

## Requirements

- iPhone with an A17 Pro chip or later, iPad with an M1 chip or later, or a Mac with Apple silicon
- iOS, iPadOS or macOS 26

## Building it

You need a Mac with Xcode 26 or later (27.3 or later if it is 27) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

1. To run it on an iPhone or iPad, copy `App/Config/Local.xcconfig.example` to `App/Config/Local.xcconfig` and fill in your signing team.
2. Run `cd App && xcodegen generate`, open `Potoo.xcodeproj` and build the `Potoo` scheme.

When Potoo opens for the first time, its setup guide leads through everything up to the first game. Start with the Mac, since it builds the games.

The Mac app holds the build host too: Me › Devices and Hosts › Build Hosts › This Mac as a Build Host turns it on, and the iPhone and iPad get their games from it.

## How it fits together

[docs/architecture.md](docs/architecture.md) describes the design: the parts, who owns which data, the engine and build-service interfaces, and the main flows from adding a game to playing together.

## Licence

[AGPL-3.0-or-later](LICENSE).
