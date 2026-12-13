# Engine runtime (nxnative)

Goal: the real `EngineRuntime` for nxnative, Mac first (the packed app's launcher as a child process), then iOS (a loaded game framework). Done when a Mac session and then a real iPhone session each settle once and correctly after a quit, a crash and a system kill, the app survives a Mac game crash, and the iPhone starts from a downloaded framework.

## Done
- `PotooNxnative` target: events file lines, per-session folder with facts, heartbeat, exit record and liveness lock, outcome mapping, environment for a play or capture session, the live session with lifecycle replay, the Mac child-process starter.
- Tests on Linux with a fake launcher script: quit, crash before and after the first frame, SIGKILL, early quit, stop, late subscriber replay, evidence kept until forget, a running orphan left out of unsettled sessions, one game at a time.

- Save calls through the engine's vendored `save_sync.c` (C target `NxnativeSaveSync`), per-commit snapshot lines, settings from `launcher.json`. macOS CI run 49136808085: all package tests passed on macOS; the iOS build failed on `Process`, now gated to Mac and Linux.
- `NxnativeArtifact` (the build service writes it into `engineData`) and `place`: files cloned, archives unpacked from ustar, paths kept inside the folder.
- iOS starter: `dlopen` of `DmGame.framework`, API check, environment, `dm_game_start`, the game's own window and scene lifecycle, input hold and stop; the session ends at its end line (tested on Linux with a starter variant).
- Launch checks and capabilities per device class; the save report shows a failed session's start save while `.pending` exists.
- Interface round two adopted: commit-addressed snapshots with commit numbers that grow across sessions, `runningSessions()`, `userIDPolicy` as `DM_DEVICE_UID`.

## Next
- Next interface round from the interface owner (`cloudChanged` check before start, `exportLocalSave`, `buildRequest` in evidence).
- First real run on the Mac once the engine's shader builds are done; then iOS.
