# nx2potoo: the nxnative build service

Goal (team plan S1): the build service runs end to end on the command line of the build Mac, every step's time and reuse is logged, the same manifest asked twice builds nothing, and later a real iPhone fetches the chunks through Burrow; speed changes to nxnative are measured before and after.

## Done

- `PotooBuildHost`: content store for sources and chunks, digest-named staging, manifest digest and build key, job merging, zero-build answers, cancel only when nobody waits, failed jobs resume from their folder, nearest-folder clones, GRDB database with an outbox, step and job timing (wall, child CPU, peak memory), deterministic ustar `FolderArchive`.
- `NXNativeBuild`: runs the NSP script with `--platform ios-framework --progress json --work-dir` in a clean environment from a worktree per engine commit, turns progress lines into steps, maps the output folder to chunks with a layout, reads the main module's build id.
- `nx2potoo import | build | jobs`.
- Tests on Linux: host flows on a test engine, archive bytes and GNU tar, progress parsing, arguments, output mapping.

- Host catalog from the packages' content metas (`nx2potoo catalog`); team signing of the framework with rcodesign; the game build id from the framework's `DMBuildID`.
- Real runs on the build Mac (one game, iOS framework, no pipeline archive): cold build 36.5 min, of which the iOS shaders 35 min; the same request again 0 s; an engine update with the same shader chain 43 s; a language change 40 s, its new code chunk 99% reusable under content-defined chunking.

## Next

- The other two games and the remaining cases (a DLC, a code mod, a second device), with every step's numbers.
- Switch `BuildLayout` to `NxnativeArtifact` from `PotooNxnative` once PR #5 lands.
- Team signing of the code chunk, the Mac target, pipeline archives per GPU, the Burrow transport and allow list, the real `BuildServiceClient`.
