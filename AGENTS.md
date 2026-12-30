# Potoo

Potoo runs console games only; PC games are out even when a port catalog lists them.

Potoo is a game launcher with friends built in, in the spirit of Steam, for iPhone, iPad and Mac from one Swift code base. Games run through an engine behind a replaceable interface; a build service on any reachable host prepares each game and devices download the result. Switch is the first platform, and nothing shared may depend on that (`docs/decisions/platforms.md`). Friends, chat, rooms and all device-to-device traffic go through Burrow, a peer-to-peer Swift package with its own repository; saves sync through the place the player chose, iCloud or a folder. How the system is designed: `docs/architecture.md`. Why each implementation choice was made: `docs/decisions/`.

## Layout

| Path | What |
|---|---|
| `Package.swift`, `Package.resolved` | The one Swift package, every module, interface and tool a target in it, and the dependency versions the tests and the app both use |
| `Sources/PotooInterface` | The interface layer: every protocol between the app and the outside world (engine runtime and the live session, build service client, room server, save cloud, system services, launch overlays), every module's public surface, the shared value types, the registries, and the data kinds the app sends through Burrow |
| `Sources/PotooFakes`, `Sources/PotooTestWorld` | An in-memory fake for every protocol in `PotooInterface`, wired together so modules and screens run without devices, hosts or network, and whole players and worlds built from them |
| `Sources/PotooAppModel` | The app layer: page models, cross-module actions, routes for every entry point |
| `Sources/PotooAssembly` | The one place that picks the implementation of every module and service for the app; it is handed its engines and knows none by name |
| `Sources/PotooEnginesOpen`, `PotooEnginesStore` | The engines a copy of the app is built with, one source folder (the second is a link to the first) and two targets: every engine, or those an App Store copy can carry. `Package.swift` picks them by what each engine declares there |
| `Sources/PotooLibrary`, `PotooInstall`, `PotooPlay`, `PotooPlayers`, `PotooRooms`, `PotooSaves`, `PotooSettings` | One module each: the games a player has, the builds on this device, sessions and play time, who plays here, rooms and records, save history and sync, settings |
| `Sources/PotooWorkshop` | The mods on a device: a folder per game and per mod, read through an engine's layout (`PotooConsole.ConsoleMods`) |
| `Sources/PotooConsole` | The files the console's games bring: system data, cheats, amiibo, mods and save folders |
| `Sources/PotooKeeping`, `NxnativeSaveSync` | Keeping the saves and sessions of every engine's games, on nxnative's own save sync in C (`vendor` stays as the engine has it; `.github/scripts/vendored-check.py --update` takes it again) |
| `Sources/PotooNxnative`, `PotooLoopback` | nxnative's runtime and its local sockets |
| `Sources/PotooPSP` | What a PSP game is: its ids, its file formats and where its parts go |
| `Sources/PotooParts` | The parts a build is made of and how a device lays them in the game's folder |
| `Sources/PotooInProcess` | Runs an engine's game inside the app on iPhone and iPad: a fresh copy of its framework for each start, its window, and the end that lets the next game start |
| `Sources/EngineReleases` | The releases of an engine on GitHub, and a framework a device downloads from them, signs and keeps up to date |
| `Sources/PotooGameApps`, `PotooMacNative`, `PotooS2Arm`, `PotooPPSSPP` | Engines whose games are apps of their own on a Mac: one runtime that starts them and plays the saves `PotooKeeping` keeps, and what each of MacNativeGames, S2Arm and PPSSPP needs of it. PPSSPP also runs inside Potoo on iPhone and iPad through the same runtime |
| `Sources/PotooSessionProgram`, `App/SessionTool` | The program Potoo starts with each of those games, which keeps and sends its saves while Potoo is closed |
| `Sources/PotooVoice` | Voice and shared games in calls: Burrow's call lines, the microphone and speaker, the audio session beside a running game, and a game's picture and sound on their way to the others |
| `Sources/PotooRoomServer` | The online server a room's host runs inside the app |
| `Sources/PotooUpdates` | The Mac app's own updates |
| `Sources/PotooSaveSync` | How saves reach a person's other devices, the same for every channel: where each save is, whose it is, and its history |
| `Sources/PotooBurrow`, `PotooICloud`, `PotooSystem` | What modules share to use Burrow, iCloud (the channel of `PotooSaveSync` and the shared files), and the system (storage, folders the player picked, notifications, controllers, logs) |
| `Sources/PotooBell` | What the app and its notification extension share: the folder with names and pictures, the keys that open a bell, and what a bell says |
| `Sources/PotooBuildClient`, `PotooBuildFolder` | A device's side of building: over Burrow, from a plain folder, and from game files the player picked |
| `Sources/PotooBuildHost`, `PotooHostBurrow`, `PotooCable`, `EngineTools`, `NXNativeBuild`, `MacNativeBuild`, `S2ArmBuild`, `PSPBuild`, `NX2PotooCommands`, `nx2potoo` | The build host: its queue and store, its side of Burrow, the cable to a device, each engine's builder and what they share, and the command line tool the Mac app carries |
| `Sources/PotooMacHost` | A Mac app's side of the build host that runs beside it: starting, following and removing it, for Potoo and for the app that is only a build host |
| `Sources/PotooConvert`, `potoo-convert` | A one-time tool that turns earlier installs into Potoo's |
| `Tests/` | One test target per module; `PotooEnginesTests` holds what every engine has to do, run on each through its stand-in in `EngineStandIns`; `PotooFakesTests` runs the main flows end to end on fakes; `PotooTestSupport` is the one way to wait for a condition and to get a temporary folder |
| `App/` | The apps: `project.yml` (XcodeGen), the views of Potoo and of `PotooStore`, the copy meant for the App Store on iPhone and iPad, in `App/Potoo`, of the Mac app that is only a build host in `App/Host`, what both show in `App/Common`, with the String Catalogs, and the pages about this Mac as a build host in `App/Hosts` |
| `App/Open` | The pages only some engines need (build hosts, game signing and amiibo), a folder each, and `Flavour.swift`, which lists them with the engines. A screen in `App/Potoo` reaches them through `FeaturePage` and never by name |
| `App/Store` | What `PotooStore` has in place of `App/Open`; `.github/scripts/store-check.py` checks a built one for modules it mustn't have |
| `App/Bell` | The notification extension of `PotooStore`: it opens a sealed bell and shows the message |
| `docs/glossary.md`, `docs/glossary/` | The interface's core terms in every language, and each language's style |

The app target in `App/` references the package as a local one.

## Checks

- `swift build` and `swift test` from the repo root, with the Swift that `.swift-version` names (swiftly picks it up), the same compiler Xcode's CI job uses. `PotooInterface`, `PotooFakes` and every target that doesn't import an Apple-only framework must build and pass on Linux too; CI runs them on Linux and macOS.
- Run local tests as CI does, with `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=8 swift test`: without the cap every test starts at once, and on a busy machine the fakes' 20-second watchdog then stops the whole run.
- Apple-only targets build on macOS (Xcode 26 or later; not 27 before 27.3). Minimum OS everywhere: iOS 26.1, iPadOS 26.1, macOS 26.
- The app: `cd App && xcodegen generate`, then build the `Potoo` scheme, and `PotooHost` for the Mac app that is only a build host. The one UI test, `App/UITests`, checks only that the system bars (tabs, Me) take taps; run it with `xcodebuild test -scheme Potoo` on the iPhone Duo simulator, where iOS stands the tab bar at the side, after changing the root view or how the window takes input. There is no screenshot tour. The maintainer reviews the look herself on her devices: make sure UI changes build and their logic is tested, and say in the report that the look wasn't checked.
- PR titles are Conventional Commit subjects (checked by `.github/workflows/pr-title.yml`).

## Design rules

Each rule has its reason; break one only after changing the design in `docs/architecture.md` first.

- **The interface layer has one owner per protocol.** A change to a protocol or shared type in `PotooInterface` changes the protocol, its fake and every caller in one commit. Every module and screen compiles and tests against these protocols and the fakes from day one, so the shape everyone touches must stay coherent; real implementations replace fakes one pair at a time without other code changing.
- **Every protocol has a fake in `PotooFakes`.** A new protocol or requirement ships with its fake in the same change, so nothing waits on hardware, hosts or other people's work to test.
- **Each piece of data has exactly one writer.** Modules never write another module's store; they call its operations or react to its events. The app layer keeps no copies, it only combines state modules already computed, so no two copies of a fact can drift apart.
- **Persist first, then notify; events are nudges, records are the truth.** A module writes its change in one transaction, then emits an event. A module reacting to another keeps its own cursor over the other's durable records and uses events only as a wake-up, so an app killed between write and event catches up on restart.
- **Outgoing data is written with the local fact.** Anything sent through Burrow is queued in the same transaction as the local change, under a stable id, and marked handed over once Burrow accepts it; receivers deduplicate by that id. Long operations (build requests, downloads, sessions, rooms) all carry stable ids and resume by id.
- **Everything that grows is registered.** Settings, engines, data and message kinds, message cards, workshop kinds and capabilities are added by registering them, never by editing code elsewhere. A setting is drawn by its kind, a card by its message kind, a feature shown by a capability name; unknown names are ignored or shown as "needs a newer app".
- **Capabilities decide what the interface offers, and every "can't" has one reason from one place,** so the library, an invite card and a notification show the same answer.
- **Engine specifics stay inside the engine runtime.** Environment variable names, file formats and save formats of an engine never appear in modules, the app layer or the interface package. Adding an engine is a runtime, its line in `engines` in `Package.swift` with its part of `linkedEngines` and, if it needs building, a build service; nothing else changes.
- **Shared code never names a console.** It asks the game's platform or its engine; only a platform's own module and the engine lists in `PotooEnginesOpen` know which console it is. What still breaks this is moved off when it is touched, never copied.
- **Online play runs in the room.** Whatever server a game needs is a module on the host's device; no room sends a game to a public server.
- **Transports:** everything between devices, people and build hosts goes through Burrow's personal records, messages, short-lived state, files, and live channels and rooms; saves are the one exception and go through the place the player chose (`SaveSync`): the app's iCloud container or a folder they picked. The shared amiibo and cheat files (`SharedFiles`) stay in the iCloud container. The build host is a person in Burrow; there is no separate build protocol. The app uses Burrow's interface and read models directly and doesn't wrap them.
- **Concurrency:** Swift 6 language mode with strict checking. Page models are `@MainActor @Observable`; each module is an actor; changes flow as `AsyncSequence`; long work (download, hash, sign, unpack) runs in tasks that propagate cancellation.
- **Storage:** SQLite through GRDB, the same as Burrow, one set of tables per module. SwiftData was ruled out because the build service shares these types on Linux.
- **Logs** record ids, phases, directions, counts, errors and latencies only: never message content, keys or raw identities.
- **Docs follow the code.** `docs/architecture.md` holds design, not implementation detail; once code and tests state a part of it, that part is deleted from the doc.

## iOS, iPadOS and macOS

- SwiftUI first, with Swift concurrency. UIKit or AppKit only where SwiftUI can't do the job, wrapped in one small representable.
- System components only. Controls, containers and styles (buttons, toggles, pickers, cards, grouped backgrounds, list rows, badges, chips, search fields, carousels) are this generation's SwiftUI components with the system's colour roles and materials: Form and Section, `.badge`, `.searchable`, Liquid Glass, ConcentricRectangle. Don't make your own. The only hand-made components are the exceptions the owner has explicitly allowed, listed under "Hand-made exceptions" in `docs/decisions/app.md` with her approval and what exactly the system lacks; "the system has none" is not a reason on its own, so ask first and list it before it lands. Dead taps and stacking bugs have mostly come from hand-drawn ones.
- Newest SDK. Every component uses the current SDK's (iOS and macOS 26) newest API and look. An older API stays only where the new one doesn't work, with the reason written in `docs/decisions/`. Colours come from the one palette in `Assets.xcassets/Palette` (generated by `.github/scripts/palette.py`) through `Theme`; the accent follows the rule in `docs/decisions/app.md`.
- Sheets and popovers are presented with `presentsSheet` and `presentsPopover`, never `.sheet` or `.popover` directly, and a question that can come while a page is on screen with `asksAfterPages`, so a tap made while a page opens or closes counts as it would once it has settled. Whether a page is on screen, moving or gone is read from the system each time; never keep a copy of it in a flag or state of our own.
- Keep the app targets thin. Models, logic, networking and storage live in package targets that build and test with `swift test`, no simulator needed.
- Don't hand-edit `project.pbxproj`. Use folder-synchronized groups so adding a file never touches the project file.
- Apple frameworks before third-party code. Dependencies come through Swift Package Manager only, pinned, each recorded in `docs/decisions/` with its licence and why.
- Unit tests use Swift Testing. UI tests (XCUITest) only for what needs the screen, and kept few.
- Nothing about signing goes in the repo: no team ID, certificates, provisioning profiles or API secrets. Signing settings come from an untracked `Local.xcconfig` (a `Local.xcconfig.example` is committed).
- Every permission has an honest usage string and is a `Permission` its feature declares, handed over in `Assembly.permissions` or, for an engine, in `EngineSet.permissions`: Settings › Permissions and the setup guide show that list, and `strings-check.py` fails on a usage string no `Permission` stands for. The feature's code asks as before; one the system reports the same before and after a no is declared in `PotooSystem` and remembers there that it asked. The privacy manifest lists every required-reason API the app and its packages use, updated in the same change that adds the API.
- The interface follows Apple's Human Interface Guidelines, especially for games: works with a game controller on every screen, Dynamic Type up to the accessibility sizes, light and dark mode, VoiceOver labels on every control, on the smallest and largest supported iPhone, iPad and Mac windows.
- Every user-facing string has a row in a String Catalog, in every language, in the change that adds it: `Localizable` for the app's own, `RegisteredText` for what packages and the engine register, `BuildSteps` for build steps. Outside views use `LocalizedStringResource` or `String(localized:)`. A string is one whole sentence with placeholders, never glued from parts; counts use plural forms; dates, numbers, sizes and durations go through formatters. `python3 .github/scripts/strings-check.py` checks the rows.
- macOS CI minutes are expensive: package tests run on Linux; the macOS job builds what only builds there.

## Working on the project

- Examples, fixtures, tests and docs use made-up data only: nothing from a real person's notes, messages, queries or life, and no summaries of private data sets.
- Everything in the repo (code, docs, commits) is English, except translations and files deliberately in another language.
- User-facing text is written in English and translated into every language of the catalogs, all complete, each in its own natural wording. Core terms come from `docs/glossary.md`.
- Ordinary implementation choices are yours: decide, write the choice and its one-line reason in the right file of `docs/decisions/` (replacing any line it supersedes, no dates), and mention it in your report. Product decisions (what players get, direction, scope, taste) belong to the maintainers; ask about those.
- If a requested approach looks weaker than an alternative, say so with the reason before building it.
- Report each state separately: implemented, tested (which checks, which real run), committed, pushed, CI. Say plainly what was not verified.
- Commit on a branch as you go. Merge to `main`, tag, release or publish only when the task asks for it.
- Keep moving: never wait for CI, a build or a review to finish. Run quick local checks for what you changed, push, and go on to the next piece; a red CI run is fixed in the next push.
- Work only in this checkout, on the current branch. Make no folders or worktrees outside it. Temporary files go under the build folder or a git-ignored path and are removed when done.

## Delegating to subagents

Do the work yourself, in your own session, by default: design, code, fixes and review. A subagent starts cold, re-reads what you already know and hands back a summary you must check, so it usually costs more than it saves. Hand off only work that is simple and would burn your context for little (a mechanical sweep over many files, a long log to search, a bulk rename), to a smaller, cheaper model that fits the job.

- A brief says what and why, not how: the goal, the decisions that apply, the non-obvious constraints, which files it owns, the checks that decide "done", and a progress file to write early and update after each step.
- When you do hand off, parallel subagents only on disjoint files. Each shared helper has one owner; tell the others to use it or wait for it.
- A subagent's summary is a claim. Read its diff and rerun the checks before building on it.
- If a review is asked for, the reviewer is at least as strong as the writer and marks each finding *likely* (hits ordinary use: data loss, crash, wrong result) or *rare* (hostile input, odd timing, limits nobody reaches). Fix the likely ones with a regression test; put rare ones in `docs/queue.md` unless the fix is cheap and local.

## Long work

- Any run can be cut off. For work longer than a few steps, keep `docs/progress/<task>.md`: the goal, what is done, decisions, what is next. Update it after each meaningful step. End it with `## Final` (what was done, checked, left over). When the work merges, move what lasts into the decisions and queue docs and delete the file.
- Finish the whole goal in one run. Don't end your turn to "wait" for something while work remains you can do.
- Leftovers and known bugs go into `docs/queue.md` the moment you find them, not into a promise in your report.

## Before building

- Before writing any non-trivial component, search for maintained libraries and better approaches. Check the licence (MIT/Apache/BSD/CC0 to ship; GPL, non-commercial and unlicensed work only as ideas, reimplemented). An engine or a room service may also be GPL or AGPL when it comes from its own public repository, with the source of each release at the same tag. Check upkeep, and that it runs on our versions. Adopt, adapt or write our own, and record why in `docs/decisions/`.
- Take versions of languages, tools, frameworks and dependencies from current official sources, not memory.

## Code

- No backward compatibility while the project has no users: when a format or name changes, change it everywhere and delete the old one. The one exception until 1.0 is a one-time move of saves and app data already on devices that run the app: keep it small, and note it in `docs/queue.md`, because 1.0 deletes all of them and starts from one clean data layout. Anything else unreadable fails closed with a clear error.
- Few general mechanisms, no special cases. When something breaks, fix the shared layer or the data, not the one call site. No hard-coded lists of names, no matching on error text, hostnames or model names as a substitute for a real signal.
- Define each list, limit or constant once and derive variants from it.
- Reproduce a bug before fixing it; a confident guess from reading code is often wrong. If two fixes built on one assumption fail, the assumption is the bug.
- Before fixing a bug, search this project's issues, PRs and history for similar ones; a bug fixed before gets its shared cause removed, never a second patch.
- CI is where tests run. Locally, compile and run only a quick check you need while writing; push the branch and let CI run the suites.
- Keep CI time low. CI runs on pull requests and `main`, only for the parts a change can affect; docs-only changes start no run. Push docs together with the next code batch. Don't sit watching a run: keep working and check its result between steps.
- Tests and scripts that start long-lived processes end them on every exit path, a kill or an interrupt included.
- If a test can't pass, explain why in the progress file. Never loosen or move an assertion to make it green.
- When a test times out now and then, look first for something the product forgets (a cleanup, a wake-up); a longer wait only hides it.
- Linux CI runs as root, so a failure made with file permissions never happens there; make it another way, such as a file where a folder should be.
- A test compares a `Reason` with all its details, or only its `.code`.
- Modules on one `FakeBurrow` count as the same device, and attaching one clears the status another published: attach them all before one publishes, or give each its own.
- Split a file by responsibility before it grows past about 500 lines (generated code and static data excepted).
- No dead code, commented-out code or bare `TODO`; unfinished work is in `docs/queue.md`.
- No comments in code. Names and structure explain it; keep one only when the code cannot be understood without it, or a tool reads it (licence header, `// swift-tools-version`). Public API in `PotooInterface` carries doc comments (`///`), since every other package programs against it.
- README and other public docs are for users. Notes for maintainers and agents go here or in `docs/`.

## Git

- Conventional Commits, one-line subjects, a body only when the why isn't obvious. The repo's local author identity is set on purpose; commits use it as configured.
- PR titles are Conventional Commit subjects (`feat: ...`, `fix(scope): ...`), because a squash merge makes the title the commit on the default branch.
- Squash merges by default. Whoever merges a branch deletes it, local and remote, in the same step (`gh pr merge --squash --delete-branch`) and runs `git fetch --prune`; only `main` and the current release branch stay.
- Right before merging, rebase on the newest `main`. If it moved since your last build, run `swift build --build-tests` again, so two branches that each build don't break `main` together.
- In GitHub Actions, reference well-known actions by major tag (`@v5`), not by commit SHA.
- Releases: a pushed tag `vX.Y.Z` builds, signs and publishes by itself (`.github/workflows/release.yml`), so everything is ready on `main` before it. Move the `Unreleased` part of `CHANGELOG.md` under the new version's heading, set the version in `App/project.yml`, squash-merge with a Conventional Commit subject (`feat: <summary> (vX.Y.Z)`), and once CI is green on that commit push the tag. To rehearse, run the workflow by hand on `main`: it does the same and leaves a draft release, to be deleted afterwards. Don't name a working branch exactly like the tag.
- The part `### In short` of a version in `CHANGELOG.md` is the text of its release: a few lines for people who never saw Potoo. Without it the release shows every line.
- Versions follow semver, and the bump comes from the commit types since the last tag: below 1.0, `feat` or a breaking change is a minor bump and `fix`/`perf` a patch; docs/ci/chore/test alone need no release. The release workflow refuses a tag whose bump is too small; run `python3 .github/scripts/release-bump-check.py vX.Y.Z` before tagging.
