# Development workflow

## Fast checks

- Swift logic: `bash Tests/run.sh`. The SwiftPM build is incremental in each checkout.
- Swift coverage: `bash Tests/run.sh --coverage`.
- Apple simulator UI tests: `bash Tests/run_ui.sh --tvos`, `--ios`, or `--all`.
  The default result directory is unique per invocation; the latest five
  worktree-local results are retained. Explicit `--result-dir` paths are never
  pruned. Persistent DerivedData is isolated by worktree. Keep the same
  worktree's UI tests serial; do not share a DerivedData path between
  concurrent `xcodebuild` commands.
- Android logic: `cd OzOTVAndroid && ./gradlew testDebugUnitTest`.

Run the narrowest relevant check while iterating, then the platform suite before
merging. Physical-device checks remain necessary for Siri Remote focus, real
provider playback, and hardware-specific behavior.

## Parallel work on one feature

1. Agree on acceptance cases, state/events, and platform-visible strings first.
   Keep fixtures language-neutral where both Swift and Kotlin implement the
   behavior.
2. Give each contributor a separate branch and git worktree. Assign ownership
   by files or module: shared policy, tvOS, iOS, Android, and tests/localization.
   Do not have parallel contributors edit the same large view or state file.
3. Keep the public contract stable while platform implementations proceed
   against fixtures or a small fake. The feature integrator owns shared project
   wiring and call sites.
4. Integrate contract, core behavior, platform adapters, then UI tests. Run
   focused checks during development and the broader platform checks before
   merge.
5. Serialize physical-device installs and tests that require the same device.
   Parallelize coding and independent simulator builds only when each has its
   own worktree, DerivedData, and simulator. On a shared workstation, serialize
   memory-heavy compiler jobs unless available capacity has been measured.

Prefer small, reviewable pull requests over batching unrelated platform and UI
changes together.
