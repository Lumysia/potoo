# MacNativeGames

[MacNativeGames](https://github.com/ly05010419/MacNativeGames) (MIT) is a set of ports: each game is translated on its own, for exact versions of it, into a Mac app that needs nothing else. It is Potoo's second engine, `macnative`.

- The engine is driven as it is, never forked or patched. The adapter (`MacNativeBuild`) calls the job interface its own launcher uses (`tools.builder_jobs classify` and `build`), and everything Potoo turns off is turned off by a file or an environment variable the engine reads. Following it to a newer version is `nx2potoo engines add macnative <commit> --upstream <version>` and nothing else.
- What it builds is asked of each version's own tables when the version is fetched (`PortFacts`) and kept beside the checkout: titles, the exact updates each port takes, and the folder its game keeps its data in. A copy of these in Potoo would be wrong with the next version. A game whose data folder can't be read out of its sources isn't offered, because its saves couldn't be found.
- Which file is which game, its icons, its control data and its build id are read by the engine's own Python modules, called from a short script inside the adapter, so a host with this engine alone needs no other.
- Its tools run with a home folder of their own (`~/Library/Caches/Potoo/macnative`, or `home` in the setup). There the files `usage-stats-off`, `build-errors-off` and `crash-reports-off` are written before anything runs, since the engine otherwise sends its makers a count and its build logs. That folder and Xcode's can't have a space in their paths: one of the libraries it makes doesn't build there, and the setup is refused instead.
- The app travels as one archive (`game/`: the app, the control data and `port.json`, what the device has to know about it), and every file of it from 64 MB up as a part of its own, so a new version of the engine sends a game's data again only when that changed.
- It runs on Macs with macOS 26 or later only. The engine has iPhone builds of two games, tried on one version each and signed in a way Potoo doesn't use.

On the Mac that plays (`PotooMacNative`; `PotooGameApps` has what holds for every engine whose games are apps of their own):

- Screenshots go to `~/Pictures/Potoo`, as nxnative's do (screenshots.md). Left alone, a port saves them to the Desktop of its own home folder, which isn't there.
- A game is a child process with a home folder of its own for each title (`Engine/macnative/titles/<title>/home`), so it shares neither saves nor settings with an app of the same port outside Potoo, and its uploads are off there too, the shaders it would ask to send included.
- Every engine plays the same save. The store nxnative keeps is the one place saves live (`SharedSaves`): a session starts by putting the current save where the port looks for it, and what the port writes goes back to the store, with the next commit number and iCloud's copy, while it runs and once more when it ends. A person who changes a game's engine goes on where they were. Passed on a save for each engine, which would leave them choosing between two histories of one game.
- The port tells nothing about a running game, so its save folder is looked at every second. A save counts once nothing in it has changed for three seconds. One from before the first frame isn't kept, and neither is one the game was still writing when it crashed: the save before it stays, and the folder as the crash left it is kept until the session after next.
- The first frame is read from the port's own log. A port whose log has no such line counts as running after three minutes.
- Quitting asks the app to quit, as its menu does, because that is when the port finishes writing; it is ended with a signal only after thirty seconds.
- Most ports keep one save folder. A game with a save for each player and one for the device starts only on a port that keeps the two apart, since mixed they couldn't be told from each other again.
