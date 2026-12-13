# nx2potoo: the nxnative build service

Goal (team plan S1): the build service runs end to end on the command line of the build Mac, every step's time and reuse is logged, the same manifest asked twice builds nothing, and later a real iPhone fetches the chunks through Burrow; speed changes to nxnative are measured before and after.

## Done

- `PotooBuildHost`: content store for sources and chunks, digest-named staging, manifest digest and build key, job merging, zero-build answers, cancel only when nobody waits, failed jobs resume from their folder, nearest-folder clones, GRDB database with an outbox, step and job timing (wall, child CPU, peak memory), deterministic ustar `FolderArchive`.
- `NXNativeBuild`: runs the NSP script with `--platform ios-framework --progress json --work-dir` in a clean environment from a worktree per engine commit, turns progress lines into steps, maps the output folder to chunks with a layout, reads the main module's build id.
- `nx2potoo import | build | jobs`.
- Tests on Linux: host flows on a test engine, archive bytes and GNU tar, progress parsing, arguments, output mapping.

## Next

- Real runs on the build Mac: cold build, identical second request, a one-change rebuild; numbers into the design's speed section.
- Switch `BuildLayout` to `NxnativeArtifact` from `PotooNxnative` once PR #5 lands.
- Team signing of the code chunk, the Mac target, pipeline archives per GPU, the Burrow transport and allow list, the real `BuildServiceClient`.
