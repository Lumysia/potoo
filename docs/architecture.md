# Architecture

Potoo is one Swift app for iPhone, iPad and Mac: a game library, a launcher and friends in one place. Games run natively through nxnative or, on a Mac, MacNativeGames or S2Arm, prepared ahead of time by a remote build service so a phone only downloads and plays. Online play uses our own room server, nxroomserver. Friends, messages and every transfer between devices go through Burrow, a peer-to-peer Swift package, with one exception: a host Mac writes the chunks an iPhone or iPad on its USB cable still needs straight into their downloads.

This document is design only: what each part is responsible for, what it gives and needs, who owns which data, and how failures recover. Function-level detail lives in the code; once code and tests state a part of this document, that part is removed. Where a decision had a real alternative, a "Considered" line says what it was and why it lost.

One rule runs through the whole design: each kind of thing has one mechanism. Every transfer between the app and the outside world uses Burrow's five things (messages, personal records, short-lived state, files, rooms and live channels); saves are the one exception and go through the app's iCloud container or a folder the player picked, and the amiibo and cheats a person's devices share are in that container too.

## 1. Goals

- Replace the earlier per-engine fork with our own app whose engine sits behind an interface, so a different or second engine never touches the rest of the app.
- Any console's games fit the same app, and PC games stay out of it: what a game is comes from its platform, how it runs from its engine.
- Launcher and friends together: finding a game, finding a person, inviting and joining a room is one path.
- Games are prepared by a build service on any reachable host (Mac first; Linux and Windows once a cross-built package installs and runs on a real device), and devices download the result.
- One thin build service per engine that follows the engine's own pipeline, caches every step by its exact inputs, rewrites game code once, shares one unsigned output across compatible devices, and times every step with the reason it reran.
- Steam-like features (workshop, mods) have their data flow and layer ownership decided now, so adding them later changes no architecture.
- No migration code while the app has no outside users, except one-time moves of data already on devices that run the app. Those are deleted at 1.0.

## 2. Hard constraints

1. On iPhone and iPad, game code must be signed native code. nxnative rewrites a game's ARM code into the executable, so each game is a `DmGame<title>.framework` with its own engine host; the app loads it. A framework signed with a certificate that the app's provisioning profile lists loads from the app's own data folder, so adding a game never reinstalls the app.
2. On iOS one process runs one game, and once the game starts the process becomes the game. Leaving the game leaves the app; the next launch returns to the library. In-game friends, chat and invite overlays therefore live in the game's process, and Burrow keeps running there.
3. On Mac the game runs as a child process, as nxnative's own Mac launcher does; the app survives a game crash.
4. Large game data (RomFS images, DLC, shader libraries) is data, not code: unsigned, stored outside the framework, not re-sent when code changes.
5. Who may sign a game's code is decided by the app that loads it, not by who built it. So the device that plays a game signs it, with the certificate its own Potoo was installed with; a build host needs nobody's key and can serve people whose Potoo is signed by someone else.
6. Hardware: iPhone with A17 Pro or later, iPad with M1 or later, Apple silicon Mac; iOS, iPadOS and macOS 26.
7. Only one room server instance can run per process; the host starts it when opening a room and stops it when the room closes. Each player's device does its own domain redirection, certificate trust, NAT check and STUN answers.

## 3. Parts

```mermaid
flowchart LR
  subgraph Phone["Potoo on iPhone / iPad"]
    UI1["Interface"] --> APP1["App layer and modules"]
    APP1 --> ENG1["Engine runtime<br/>(loads the game framework)"]
    APP1 --> BUR1["Burrow"]
    APP1 --> RS1["Room server<br/>(host only)"]
  end
  subgraph Mac["Potoo on Mac"]
    UI2["Interface"] --> APP2["App layer and modules"]
    APP2 --> ENG2["Engine runtime<br/>(game child process)"]
    APP2 --> BUR2["Burrow"]
    APP2 --> RS2["Room server"]
  end
  subgraph Host["Build host"]
    BS["nx2potoo build service"] --> NX["nxnative build pipeline<br/>(one named version per build)"]
    BS --> CACHE[("Step results<br/>by input digest")]
    BS --> SRC[("Game sources and keys<br/>(never leave the host)")]
    BS --> BURH["Burrow<br/>(the host is its own person)"]
  end
  ICLOUD[("iCloud<br/>saves")]
  NET(("Burrow network"))
  BUR1 <--> NET
  BUR2 <--> NET
  BURH <--> NET
  APP1 -. "saves" .-> ICLOUD
  APP2 -. "saves" .-> ICLOUD
```

| Part | Responsible for | Gives | Needs |
|---|---|---|---|
| Potoo | Library, install, launch, saves, rooms, workshop, friends UI; one code base for three platforms | Everything the player sees | Burrow, engine runtime, build service, room server, iCloud, system services |
| Burrow | Identity, devices, friends, groups, messages, personal-record sync, short-lived state, live channels, rooms, files, encryption | Swift interfaces and observable read models | Network, local storage, keychain, system push and background time |
| Engine runtime | Runs an installed game on this device and reports the session; hides every engine-specific switch and format | One interface: what this game can do here, start and end a session | Installed artifacts, the engine host |
| Build service (one adapter per engine) | Turns a build manifest into downloadable artifacts, caching and timing every step | Capabilities, submit, progress, cancel, download | The engine's build pipeline, game sources, keys, toolchain |
| nxroomserver | Plays the game's official online service (NEX, NPLN) on the host's device | Start, stop, logs | The host process and the app's virtual LAN |
| iCloud | Saves, and beside them the amiibo and cheats a person's devices share | File sync and conflict versions | An Apple account |

**One source for the engine version.** A version of an engine is one commit of it, named for people after its upstream version (`1.0+potoo.2` is Potoo's second change to 1.0). For nxnative the commits are on the branch that carries the patches the app needs. The host lists the versions it offers, its owner picks the one it builds with or turns the engine off, and a player may pick another for a game on their device; a build states only the commit. Considered: keeping a patch queue in the app repo and naming the engine by "upstream commit + patch digest"; every build would apply patches first, conflicts would surface late, and two repos would need aligning.

**Each engine is a pair:** a build service on the host and a runtime on the device, speaking only through an artifact manifest whose format that engine defines. The host describes each engine it has (`EngineTraits`: which devices and systems its games run on, what they need of the device, where it builds), and a device decides from that and from its own hardware whether it can use it. Adding an engine adds a pair and nothing else.

## 4. Layers inside the app

```mermaid
flowchart TB
  subgraph L1["Interface (SwiftUI; each platform its own windows and navigation)"]
    V1["Library"] ~~~ V2["Game detail"] ~~~ V3["Friends and chat"] ~~~ V4["Room"] ~~~ V5["Workshop"] ~~~ V6["In-game overlay"]
  end
  subgraph L2["App layer (observable page models, main actor)"]
    A1["Cross-module actions<br/>e.g. join room, start game"] ~~~ A2["Notifications and to-dos"] ~~~ A3["Navigation and focus"]
  end
  subgraph L3["Modules (each owns its data)"]
    M1["Library"] ~~~ M2["Install"] ~~~ M3["Play sessions"] ~~~ M4["Saves"] ~~~ M5["Rooms"]
    M7["Workshop and mods"] ~~~ M9["Settings and input"]
  end
  subgraph L4["Interface layer (protocols only)"]
    P1["Engine runtime"] ~~~ P2["Build service client"] ~~~ P3["Room server"] ~~~ P4["Save cloud"] ~~~ P5["System services"]
  end
  subgraph L5["Implementations"]
    I1["nxnative runtime (iOS framework / Mac child process)"] ~~~ I2["Build client over Burrow"] ~~~ I3["RoomServerKit"] ~~~ I4["iCloud folder"] ~~~ I5["Files, notifications, device, controllers"]
  end
  BUR["Burrow (own package; used directly)"]
  L1 --> L2 --> L3 --> L4
  L4 -. "implemented by" .- L5
  L1 --> BUR
  L3 --> BUR
```

| Layer | Responsible for | Gives | Needs |
|---|---|---|---|
| Interface | Drawing, touch, keyboard and mouse, controller focus; sidebars on iPad and Mac, tabs on iPhone | What the player sees | Page models' state and actions |
| App layer | Splits a player action into cross-module steps, gathers notifications, manages focus across windows | One observable model per page: state, progress, possible actions and why others aren't possible | Module operations and events |
| Modules | One kind of data and its rules each; only the owner writes it | Async, cancellable operations and change events | Interface-layer protocols, Burrow |
| Interface layer | The protocols between the app and the outside world, with no engine, network or file-format detail | Lets every module test against fakes | Nothing |
| Implementations | nxnative, the build service, RoomServerKit, iCloud, the system | Real implementations of the protocols | Outside libraries and the OS |

The working rules that follow from this (one writer, persist then notify, events as nudges with cursors, outgoing data written with the local fact, registration, capabilities and reasons, concurrency, storage, logs) are in `AGENTS.md`, "Design rules".

### 4.1 Modules

| Module | Responsible for | Owns | Offers | Depends on |
|---|---|---|---|---|
| Library | Which games the device has and how each is played (version, DLC, mods), the same for every player; each player's favourites and categories | The device's entries and play choices; the player's collections | Queries, edits, choosing a setup; "play choice changed" | Build client (host catalog), Burrow records |
| Install | A game on this device from "not prepared" to "playable": request, download, verify, sign, place, keep the old version and roll back, delete | Local install records | Prepare, cancel, delete, verify, roll back; state and progress | Build client, system services |
| Play sessions | Start and end a session, play time; the only publisher of "playing now" | One record per session | Start, current session, history; "session ended" | Engine runtime, saves, settings, rooms, Burrow short-lived state |
| Saves | Compare cloud and local before a session, let the player choose on conflict, snapshots and rollback, user-id policy | Sync baselines, snapshot history, policies | Check, choose, roll back, list snapshots by commit; "save committed" | Save cloud, engine runtime |
| Rooms | Open, join, seats, virtual LAN, room server, diagnostics | Rooms and seat tables (host writes), local membership | Open, invite, enter, leave, kick; state and diagnostics | Burrow rooms and channels, room server, engine runtime |
| Workshop and mods | Keep a game's mods, share them within a circle, verify origin, stop conflicts, build mod sets | The mods folder | Add, share, get, enable; "mods changed"; launch overlays | Burrow messages and files, library |
| Settings and input | The settings registry, layered values, controller mappings and touch layouts | Values per layer, layouts | Register, read, write, resolve per session; "value changed" | Registrants, Burrow records |

### 4.2 Platform differences

| | iPhone | iPad | Mac |
|---|---|---|---|
| How a game runs | Load the framework; the process becomes the game | Same | Child process; the app keeps running |
| Back to the library | Leaving the game leaves the app | Same | Close the game window |
| In-game overlay | SwiftUI panel in the same process | Same | The app's own floating window |
| Can host a room | Yes, while in the foreground | Yes, same | Yes, preferred |
| Can be a build host | No | No | Yes |

Considered: one app per game on iPhone, nxnative's default. Friends, rooms and saves would exist in every game app, and adding a game would mean reinstalling. Considered: loading games in-process on Mac too. A crash would take friends and the room with it; the child process is the path nxnative's Mac launcher already tests.

### 4.3 Players on a device

A device has players, like a console's users: each has a name and a picture (a registered animal on a registered colour), their own favourites, settings, saves and play history, and optionally their own online identity. The games are the device's: every player sees the same library and plays every game on it, as every user of a console sees its home menu. A fresh install has one local player; an identity exists only once the player creates, links or recovers one.

- **Two layers.** The device keeps the player list and who plays now, the library's games and each game's play choice (one install per game, so one choice), installed games (the installer's database, chunks and builds), the engine and its caches, build folders and This Mac's host agent. The history and backups of saves are the device's too. Each player keeps their collections, settings, save choices and play databases under `Players/<id>/` and a Burrow identity named by their id in the shared Burrow folder: identity, friends, chats and presence; play history and the recently-played order built from it; favourites and categories; their user slot's saves; settings, layered as a person's preferences are, so a new player starts from the defaults. Those tables are personal records handed to whichever Burrow is connected, so sharing them across identities would send one person's changes to another's. Hosts are people, reached through the open player's identity; a local player plays every installed game but adds and updates only from This Mac or a build folder.
- **Switching reopens the player's part and leaves the device's running.** The assembly opens the device once, with what runs on it whoever plays (the home menu, the installer and its downloads, the build clients, This Mac's host), and a player's part (their databases, rooms, sessions, saves, settings, collections, Burrow) for one player at a time; switching closes that part whole and opens the other, and the app layer gets a new model. A player lends the device their Burrow: what they asked a host for comes to their identity alone, so when they leave, their Burrow stays open until those downloads are in, then closes. No module needs a "change identity" path. A running game blocks a switch, as on a console; rooms are left (a hosted one closes); only the open player is online, besides one whose downloads are still coming. The device remembers the last player and can ask who plays at launch (off by default).
- **An identity belongs to one player on a device.** A player's identity name and picture are also the identity's profile, which friends see. Signing out forgets the identity on this device and leaves a local player; removing a player erases their folder after signing out. A new player is either local or added together with an identity they create, link or recover, while the open player stays open; an identity already used by a player here is refused, and a recovery phrase before anything goes online.
- **Saves follow the identity.** An online player's saves sync through files of their own in the iCloud container (named by a digest of the person id), so two people on one Apple account never share one; a local player's saves stay on the device. Players are user slots of the device's one save root, as users of a console are: each keeps the slot they got first (the lowest free one), their account saves are under it, a game's device-wide save (an Animal Crossing island) is everyone's, and before each session the runtime lists every player in the engine's user registry so a game's own user picker and local multiplayer offer them. The device's save syncs on its own across one Apple account's devices, and every online player's syncs whatever slot they have.

## 5. Data ownership

| Data | Module | Stored | Visible to | Sync |
|---|---|---|---|---|
| Game sources and keys | Build service | Build host | The host only | Never leave the host |
| Step results and artifacts | Build service | Build host | Allowed people | Devices download by digest |
| Library entries, play choice (version, DLC, mod set) per game | Library | Device database | Every player on this device | Not synced: each device has its own games |
| Favourites, categories | Library | Player database | The player | Burrow personal records, own devices |
| Install intent (which device installs which choice) | Install | Local database | The player | Personal records, keyed by device |
| What this device has installed | Install | Local database and the installs folder (excluded from backup) | This device | Not synced |
| Session records and play time | Play sessions | Local database | The player | Personal records, one value per device, merged on read |
| Playing now, room joinable | Play sessions | Memory | The player and friends | Burrow short-lived state |
| Saves | Saves | Local, through the engine's sync folder into the chosen place | The player | The app's iCloud container or a folder the player picked, one at a time |
| User-id policy, slot owners | Saves | Local database | This device | Not synced |
| Console keys, system data | The engine's console files | The app's folder and the engine's system folder | This device | Never leave the device |
| Amiibo collection; each game's cheat files and the player's choices | The engine's console files | Shared files: the iCloud container beside saves, or the device without iCloud | Every player on the Apple account's devices | iCloud, as plain files |
| Amiibo catalog | The engine's console files | Caches | This device | Each device fetches its own stamped copy from the public source |
| Settings, mappings, touch layouts | Settings and input | Local database | The player | Personal records; touch layouts per device class |
| Friend activity (started playing, finished) | Play sessions | Local database | The player and friends | Grow-only personal record visible to friends, kept 30 days; each kind can be turned off |
| Save lineage | Saves | One append-only file per device in the game's cloud folder | The player | With the saves |
| A game's mods on the device | Workshop | The mods folder, a folder per game and per mod | Every player on this device | Not synced; shared as workshop entries |
| Shared mods | Workshop | The conversations they were sent in | The people of that conversation | Burrow messages (the entry) and files (its archive) |
| Rooms, seat tables | Rooms | Host memory, members cache | Room members | Host sends versioned tables over Burrow live channels |
| Room chat | Rooms | Host and members, memory only | Room members | Host numbers each line and sends it to every seat over the Burrow room |
| Friends, groups, chat, identity, devices | Burrow | Burrow's database | Burrow's rules | Burrow |
| Screenshots | The engine | The device's photo library on iPhone and iPad, files in the Pictures folder on a Mac | The player | Not synced by the app |

**Rooms are open to all friends by default.** A host picks "All Friends" (the default) or "Invite Only" when opening and can switch later. In an all-friends room Burrow puts the room ticket into the status friends see, so friends find the room on the host's row and join with one tap, no approval. In an invite-only room only invite messages and links carry the ticket, and they can reach people who aren't the host's friends. Entry is a valid ticket plus a real Burrow identity; if a ticket leaks, the host gets a new link, the old ticket stops working and people inside stay. Seat limits, kicking and blocking work in both. A person hiding from friends shows no ticket. Approving each request is only for public rooms, which run under a temporary identity, relay only, after the host and each guest accept what playing with strangers reveals; anyone can hide a listed room or block a member on their own device.

**Friend activity** (started playing, finished a game) shows on the friend's row, their profile, the game's page and Activity's Playing Now and Friends Are Playing, never as posts in the Activity feed and without notifications: it is generated and plentiful, while posts are what people write for others.

Considered: saves through Burrow records and files, so all sync has one mechanism. Saves are whole binaries, iCloud already keeps conflict versions and storage, and nxnative's save sync is built around one cloud folder; Burrow would gain storage and conflict duties for the sake of one fewer mechanism.

## 6. Burrow and the app

Burrow knows nothing about games, engines or room servers. The app relies on it for identity (person, device, device list), friends and groups, typed messages (the app's kind name, format version, body and file references, stored and delivered without being read), four delivery styles registered per data kind at startup (personal records with a fixed merge rule, persistent messages, short-lived state with expiry, live channels), rooms (one host, tickets, reconnect grace, forwarding), content-addressed chunked files with any number of sources, and change signals as `AsyncSequence` plus observable read models used directly by the friends and chat screens. The app gives Burrow a storage folder, a keychain group, push and background hooks, and attachment files.

**The build host is a person in Burrow**, not one of the owner's devices (a device could read all of the owner's messages). People who may use it befriend it; it accepts jobs by person id.

| Task | Burrow mechanism |
|---|---|
| Which games the host has | A catalog message from the host; a newer one replaces the older |
| Host online, abilities, queue | The host's short-lived state |
| Submit or cancel a build | Persistent message to the host (queued while offline) |
| Build progress | The host's short-lived state, one entry per job, at most once a second |
| Build finished or failed | Persistent message back with the artifact manifest |
| Download artifacts | Burrow files by digest, also from the player's other devices nearby |
| Which chunks I keep | Message to the host so it retains them |

Considered: an HTTPS service on the host, or a request protocol over a live channel. The first needs open ports, its own authentication and offline notification; the second needs its own resume and progress. Burrow already has all of these, and workshop files and screenshots use the same path.

## 7. Engine interface

The app knows only the runtime interface; another engine is another build service and another runtime. What belongs to the console rather than to the engine (ids, files it needs, art, buttons, save format) is the game's **platform**, the same for every engine that plays it (`docs/decisions/platforms.md`).

- **Capabilities:** what this installed artifact can do on this device (local wireless, online rooms, cloud saves, multiple user slots, cheats, resource mods, code mods, HDR, in-game overlay). The app decides what to show from capabilities alone, never from the engine's name.
- **Settings registration:** the runtime registers each game's settings with the settings module and, at launch, turns resolved values into whatever the engine reads (section 12).
- **Start a session** from a session plan and get back **the live session**, valid until the session ends; what a plan holds and what flows in and out are `SessionPlan`, `EngineSession`, `EngineEvent` and `EngineCommand` in `PotooInterface`. On iOS this is an in-process call; on Mac it is a local connection between the app and the game process. Considered: passing online parameters once through the environment; seat-table changes, virtual LAN traffic and overlay input could not reach a running game.
- **Settling the previous session:** on iOS the session ends with the process, and a system kill writes no "ended". The engine writes events to a file and the app writes a heartbeat; on the next launch a session with a start and no end is settled once at the last evidence.
- **Save rules inside the engine:** a player with no name in the cloud neither fetches nor uploads; before "playable" a session may fetch but never upload, and saves written before the first frame are provisional: when no first frame follows, the next start puts back the save from before them.
- **A new version's first session can roll back:** a snapshot and the old install are kept until the new version first reaches "playable"; until then its saves stay local.
- **User slots:** the engine has slots 1 to 8 and the app picks one per session. Cloud saves are named by person, so someone can have another slot on each device; local players keep local saves. The cloud has one writer while a game runs: Potoo's session program on Mac, the app itself on iOS. The saves module only picks the version before launch.
- **Playable and last evidence:** "started" is written before the game really runs and "ended" may be missing, so each session also has "playable" (the engine's first-frame event) and "last evidence" (heartbeat on iOS, the live session on Mac). Play time and launch failure are judged by these.
- **Overlay hooks:** the player opens the in-game overlay from inside the game; while it is up, input goes to it, and a game played alone is suspended as a console's home menu suspends it, while one in a room keeps running; closing it hands input back.

Engine-specific names (environment variables, settings storage, save formats, cheat layout, shader chain versions) stay in the runtime. On an engine change, library, friends, unlocks and raw saves stay; installs are prepared again; saves the new engine can't read are kept as they are with the reason shown.

## 8. Room services

A room is the same for every console. What answers for a console's own servers in a room is a `RoomServer`. `RoomServices` holds them all, gives a game's connection to the one that knows its port, and starts only those the room's services name.

- A service runs only on the host's device and stops when the room closes. RoomServerKit plays Nintendo's (NEX and NPLN), and `PSPGroupServer` finds the consoles near each other for a PSP game's ad hoc mode.
- No room leads a game to anybody else's server. A game whose online service nobody has written yet shows its online play as not available.
- For NEX and NPLN each member's device redirects the game's service domains to the host, trusts the room certificate and answers NAT checks and STUN; the rooms module passes this to the engine through the session plan's online parameters.
- One RoomServerKit per process, so a device hosts at most one such room at a time; on iOS it starts before the game.
- **The seat table is the only source of identity.** Each seat names the person, device, user slot, the online account the game signs in with and the name other games show. The host writes it, members read it, and it is versioned. Game login, in-game friend lists and room-server matchmaking all read the same version. Considered: each device deriving seats from the member list; any difference in derivation breaks matchmaking.
- A path change (relay to direct) never changes seats.

Burrow rooms decide who may enter, reconnect grace and forwarding; the rooms module owns seats and the virtual LAN; a room service only answers the game.

## 9. Build service (summary)

- The host is a Burrow person; the app talks to it with messages, short-lived state and files (section 6).
- The app submits a **build manifest**: title, content digests of base, update and DLC, ordered code mods, engine and its commit, target (platform and minimum OS), and the build options that change output. Resource mods are not in it; they are overlaid at launch. The host freezes the final build key (toolchain identity, capture results) when the job actually starts.
- The host answers with a job id and planned steps (which can be reused), then pushes progress and results. After a disconnect the device resumes by request id.
- Artifacts are chunks with their own digests: **code** (the framework or app, unsigned), **shader library**, **pipeline archives** (one per GPU architecture, optional, sent after the build as `PipelineReady` because one takes far longer than the build; the device plays without it and adds it without a switch), **game data image** (shared by every platform), **DLC images**, **recommended settings**. Devices fetch only the chunks they lack.
- Signing happens on the device that plays the game. Chunks and their digests are of the unsigned build; the signed copy is made from them when the build is placed, and belongs to that device alone. The certificate and its private key are imported on each device and stay in its Keychain. Considered: signing once on the host with the team certificate, as Potoo first did; it kept the key in one place, but the host could then build only for apps signed by that same team, so friends could not share one, and every host had to hold somebody's key.

## 10. Main flows

### 10.1 Add and prepare a game

```mermaid
sequenceDiagram
  actor P as Player
  participant UI as Interface
  participant LIB as Library
  participant INS as Install
  participant BC as Build client
  participant BS as Build host
  P->>UI: Sees the host's games under "Add game"
  UI->>LIB: Choose version, DLC, mod set
  LIB->>LIB: Store the play choice (the device's)
  LIB-->>INS: Event: play choice changed
  INS->>BC: Request artifacts for the choice and this device's target
  BC->>BS: Message: submit
  BS-->>BC: Message: job id and step plan
  loop each step
    BS-->>BC: Short-lived state: step, progress, reuse or rerun reason, time
    BC-->>INS: Progress
  end
  BS-->>BC: Message: artifact manifest (chunk digests and sizes)
  INS->>INS: Compare with local chunks, fetch only missing ones
  INS->>INS: Verify, lay out for the engine, sign the code
  INS->>INS: Switch atomically; keep the last build that played until the new one does
  INS-->>UI: Installed, waiting for first launch
```

Three things are stored apart, each with one owner: the **play choice** (library; how the game is played on this device, the same for every player on it), the **install intent** (install; which device installs which choice, keyed by device, so deleting on one device is never undone by another), and the **concrete request** (install; the choice resolved for this device's platform and chosen host into a fixed build manifest, never changed once sent; a later choice makes a new request). A device only switches to a request whose artifacts are downloaded, verified and signed; a late result for an older choice stays in the cache.

The install state (`InstallState`) keeps the installed build and a preparation in progress apart, so a failed update never touches the build that launches. How installs are stored, switched, rolled back and cleaned up is in `docs/decisions/` under "Library and install".

| Failure | Recovery |
|---|---|
| Host offline or phone disconnected | The job continues; the phone resumes by request id; installed games still play |
| Build fails | Show the failed step and its log tail; the old version is untouched |
| Download interrupted | Resume by chunk and offset; verified chunks aren't fetched again |
| Device plugged into the host Mac | The cable is the only source while it writes; Burrow continues from where it stopped once it is unplugged |
| The cable helper crashes | Only the helper ends; `serve` logs how and starts it again after a wait that doubles from 5 s to 10 minutes, and builds and Burrow downloads go on |
| Not enough space | Computed from the manifest before starting; suggest what can go |
| Certificate or profile near expiry | Don't switch versions; remind to renew |
| Game running | Never replace files in use; wait for the session to end |
| New version fails its first launch | One step back to the old version |
| Two devices request the same manifest | The host merges them into one job |

### 10.2 Start and play

```mermaid
sequenceDiagram
  actor P as Player
  participant VM as App layer
  participant SES as Play sessions
  participant SAV as Saves
  participant SET as Settings
  participant WS as Workshop
  participant ENG as Engine runtime
  participant BUR as Burrow
  P->>VM: Start
  VM->>SES: Start a session
  SES->>SAV: Pre-launch check (cloud vs local)
  alt both changed
    SAV-->>VM: Player must choose
    P->>VM: Picks one (the other is kept)
  end
  SES->>SET: Resolve this session's settings
  SES->>WS: Ordered resource overlays
  SES->>ENG: Start with the plan
  ENG-->>SES: Started
  ENG-->>SES: Playable (first frame)
  SES->>BUR: Short-lived state: playing
  ENG-->>SAV: Save committed (commit number)
  ENG-->>SES: Ended (outcome)
  SES->>SES: Record the session, settled once
  SES->>BUR: Withdraw "playing"
```

Every entry point (library, "Join" in chat or a notification, home-screen shortcut, room restart) goes through this one start. Online play only adds a room request to the plan (10.3).

| Failure | Recovery |
|---|---|
| Launch fails | Show the engine's reason; no play time, no "playing" |
| Crash, GPU reclaimed | Record the outcome, offer diagnostics; saves stand at the last commit |
| Killed by the system | Settled at the last trusted time on next launch; stale "playing" withdrawn |
| The place saves sync with is unavailable | The player may play offline; no upload; compared again next launch |
| Same game playing on another device | Warn from "playing now"; changes on both sides are chosen between next launch |
| Device too hot | The engine drops to normal performance mode; a note at launch |

### 10.3 Play together

```mermaid
sequenceDiagram
  actor H as Host
  participant RH as Host rooms
  participant RS as Room server
  participant BUR as Burrow
  participant RG as Friend rooms
  participant SES as Friend sessions
  participant INS as Friend install
  participant SAV as Friend saves
  participant ENG as Friend engine
  actor F as Friend
  H->>RH: Open a room (game, build, gameplay mod digest)
  RH->>BUR: Open a Burrow room, get a ticket
  opt game needs an official service
    RH->>RS: Start
  end
  RH->>RH: Seat table v1 (the host in seat 1)
  H->>RH: Invite a friend
  RH->>BUR: Message: invite card (room, ticket, expiry, build)
  BUR-->>F: Invite in chat and notifications
  F->>SES: Join (chat, notification and friends list use one action)
  SES->>INS: Matching build installed?
  alt no
    INS-->>F: Prepare that build first (10.1)
  end
  SES->>RG: Enter the room
  RG->>BUR: Enter with the ticket
  BUR->>RH: Someone entered
  RH->>RH: Check friend, ticket, build; assign a seat
  RH-->>RG: Seat table v2 (to every member)
  Note over F,RG: The friend sits in the room and can chat
  F->>SES: Start the game in this room
  SES->>SAV: Pre-launch check
  SES->>RG: Room parameters for the seat, if the build still fits
  SES->>ENG: Start with room parameters
  RG->>ENG: LAN traffic from other seats, new seat tables
  ENG-->>RG: LAN traffic from this game
  RH->>BUR: Edit the invite when full or closed
```

A friend joins from an invite card, from the host's row (the ticket in the host's status) or from a link; all three are one pass and one action. Joining takes a seat and nothing more; each player, host or guest, starts their own game from the room, and the build is checked again then. A failed or cancelled launch, a save question left unanswered and a game that ends all leave the player in their seat, which is freed when they leave, when the host removes them, or when their device has been gone longer than the grace time. A device is in one room at a time. The invite card's "can still join" is kept current by the host editing the invite message, not by presence, which may be hidden from some friends. Online diagnostics confirm three stages separately: entered (Burrow connected), matched (the game found the same session on the room server), packets both ways (every seat received from every other), all recorded under the room id and seat-table version without contents, keys or raw identities.

| Failure | Recovery |
|---|---|
| Invite expired, room closed, ticket revoked | Tell the friend why; never reopen the room |
| Game version or gameplay mods differ (paired games that share a local communication id count as one game) | List the differences and offer to prepare the matching build; never push or run someone else's code |
| Relay to direct, network change | Seats stay; Burrow repairs the path; a returning member keeps the seat within the grace time |
| Host iPhone goes to the background | The room drops, so the host is told to stay in front; a Mac is preferred as host |
| Room server error | Logged; the host can restart the session with the same seat table |
| A device revoked by its owner | Loses entry; removed at once if inside |

### 10.4 Continue on another device

Device A ends a session; the session sends the player's and the device's save to iCloud; A writes the session record (with the committed save's digest), settings as personal records, which reach device B. B installs the same manifest if needed (usually already on the host), then compares cloud and local before launch. The engine names both copies by digest; the save lineage decides. Every commit, restore, import and choice adds a node with its parents to a per-device file in the game's cloud folder, so the history travels with the save even before a device has a Burrow identity. B starts without asking only when the lineage has one head and both copies lie on its path. Two heads (both devices played out of touch, even when the cloud already settled on one side by itself), or a cloud save whose history hasn't arrived, make B ask; if the cloud isn't yet the digest A recorded (iCloud can be slower than Burrow), B says the newer save hasn't arrived and waits, or the player explicitly plays offline. A choice is recorded as a lineage node and passed to the engine with the cloud version it was made against, so a newer cloud save arriving meanwhile is never overwritten; the side being replaced is kept as a snapshot. A save that arrives during a session is compared at the next launch. Games whose world follows the person can opt into a shared user id; otherwise each device keeps its own. Family members sharing a device each have a slot, and an online one's saves follow them.

### 10.6 Mods and workshop

| Kind | Example | Takes effect | Rebuild |
|---|---|---|---|
| Resource mod | Textures, text, music | Overlaid in order at launch | No |
| Code patch | IPS, pchtxt | Applied when game code is rewritten | Yes, part of the build manifest |
| Code plugin | exl plugins | Loaded at runtime on Mac; compiled in on iPhone | On iPhone |
| Cheats | Atmosphère cheat files | Placed by build id where the engine reads them | No |
| Other circle content | Guides, touch layouts, mappings, shared saves | Used by their own module | No |

A person shares a mod they have by sending its entry (what it is, the games and builds it fits, the digests of its parts) with its files attached into a conversation: a friend, a group, or their own devices. A receiver's workshop takes only an entry its sender wrote, fetches and verifies the files against the entry, and adds the mod; switching it on changes the play choice, so a set with code mods leads to a new build (10.1) and game-file mods take effect at the next launch. Considered: baking every mod into the data image; a texture swap would rebuild and re-download gigabytes.

The build host is outside the conversation a mod was shared in, so a code mod reaches it as an attachment of the submitting device's build message, visible only to that person and the host. A device without the file keeps the old set and says why. On a shared host, artifacts made from someone's code mod are reusable only by submitters who attached the same file.

| Failure | Recovery |
|---|---|
| Damaged file, or an entry its sender didn't write | Not added |
| Two mods replacing one game file | Stopped before the set is made, with the conflict shown |
| Mod no longer fits after a game update | Listed with the reason, left out of the launch |
| Playing online with mods | Gameplay mod digest computed at room open; differences listed (10.3) |

## 11. Failure principles

- Every long operation has a stable id; interrupted work resumes by id and duplicates are ignored by id. Modules promise replay and deduplication, not exactly-once delivery.
- New things replace old things only after verification, and the old stays until the new has been used once.
- A session is settled once; a late event from an earlier session never ends the next one.
- On error, release resources: input, save write access, channels, the room server.
- One reason from one place for every "can't".
- Logs hold what diagnosis needs: ids, phases, directions, counts, errors, latencies.

## 12. Settings

Settings are registered by whoever needs them and drawn generically. Three things are kept apart and only the third is a setting: plumbing and diagnostics (paths, chain numbers, debug switches; the runtime fills them in), per-game compatibility facts (the engine's tested defaults, plus an optional recommended-values file shipped with the artifacts), and real personal choices (few, mostly global). The goal is defaults that are right, not a settings page per game: the settings page is global first, and a game's page shows the common items with the rest under More Settings, each in a place of its own, with what was changed for the game marked.

| Registrant | Examples | When |
|---|---|---|
| Engine runtime | Frame rate, render scale, HDR, rumble | When a game is installed or updated |
| Build service | Only options that change the build's output (none for nxnative: the game language is read at launch, and pipeline archives follow the device's GPU architecture) | In the host catalog |
| App modules | Library sort, always ask on save conflicts, presence visibility, Wi-Fi-only downloads | At app start |
| Mods | Variants of a resource pack | On subscribe |
| Input | Controller mapping, touch layout | Registered by the engine runtime |

Values are layered, later layers winning: registered default (per platform), the game's recommended value, the person's choice (global or per game, synced), the device class's choice (synced), this device's choice (local), and this session's temporary change (not saved; room-required settings live here). Each setting says which layers it allows; the UI shows where a value comes from and can step back one layer. Only values that differ from the layer below are stored, so default updates flow through. Delivery belongs to the registrant: the settings module computes values; the engine runtime turns its own into what the engine reads, the build service writes build-affecting ones into the manifest, and modules read their own. Considered: one settings page per game exposing every engine switch; most switches are plumbing or game facts. Considered: settings as engine environment variables with app settings elsewhere; that keeps two systems and pushes options into the engine's list.

## 13. Extending

| To add | Register in | Provide |
|---|---|---|
| An engine | The engine registry at app start | A runtime (capabilities, settings, sessions) and, if it builds, a build service speaking the same message kinds |
| A platform | The platforms known to the app and the host | Its ids, files, art, buttons and save format, and at least one engine that plays it |
| A room service | The room services, by id | The module: start, stop, logs, the ports it answers on and its own identity for a seat |
| A build host | Nothing: befriend it and get on its allow list | The build service on the host, reporting abilities through short-lived state |
| Synced data | Burrow's data registry | The owning module and its merge rule |
| A message or card | The data-kind registry and the card registry | Payload and version; a card view; unknown kinds show "needs a newer app" |
| A setting | The settings registry | The definition; for a new kind, one editor |
| A workshop kind | The workshop kind registry | Which module uses it and how it takes effect |
| A capability | A name in the capability set | The runtime reports it; the interface checks it by name and ignores unknown names |
| An input device | GameController provides controllers; the engine registers mappable buttons | The new button names |
| A Steam-like feature | A new module registering its data, messages, cards, settings, workshop kinds and capabilities | The module; the app layer adds one composition for cross-module actions |

## 14. Licence

Potoo's own code is AGPL-3.0-or-later. It links the room server (AGPL-3.0-or-later) into the same process, so one licence is simplest. Upstream NX2Apple and nxnative are MIT; reused code keeps their notices.

## 15. Open

- Linux and Windows hosts follow the approach a community fork already proved (LLVM clang with ld64.lld, an SDK unpacked from Xcode's archive, Apple's Metal compiler for Windows, under Wine on Linux), built into the nxnative branch itself. Whether Mac moves to the same LLVM path is decided by a comparison test.
- Shader libraries and pipeline archives live outside the code bundle; reading pipeline archives from outside needs a first try.
- A second engine (for example native Mac ports) would need only a new runtime and possibly no build service. The host's engine list and the engine registry are ready; the first version ships with nxnative only.
- Whether friends may use a build host: supported by design (befriend and allow-list); the first version serves the owner's devices only.
