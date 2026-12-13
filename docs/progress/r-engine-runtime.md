# Engine runtime (nxnative)

Goal: the real `EngineRuntime` for nxnative, Mac first (the packed app's launcher as a child process), then iOS (a loaded game framework). Done when a Mac session and then a real iPhone session each settle once and correctly after a quit, a crash and a system kill, the app survives a Mac game crash, and the iPhone starts from a downloaded framework.

## Done
- `PotooNxnative` target: events file lines, per-session folder with facts, heartbeat, exit record and liveness lock, outcome mapping, environment for a play or capture session, the live session with lifecycle replay, the Mac child-process starter.
- Tests on Linux with a fake launcher script: quit, crash before and after the first frame, SIGKILL, early quit, stop, late subscriber replay, evidence kept until forget, a running orphan left out of unsettled sessions, one game at a time.

## Next
- Engine answers on per-commit save hash and snapshots, and on save calls without a game.
- `place` with the build service's artifact layout, `settings` from `launcher.json`.
- First real run on the Mac once the engine's shader builds are done; then iOS.
