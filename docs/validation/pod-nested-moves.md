# Pod nested directory moves (2026-11-30)

Extends the bounded local Pod directory move (`PodPathMoveTool`, Task 4b/4c) from top-level directories to nested relative paths.

## Behavior
- Source and destination: 1–4 components, each `[A-Za-z][A-Za-z0-9_-]{0,99}`, at most 200 bytes; no `.`/`..`, empty, leading/trailing or repeated separators. Paths must differ case-insensitively and neither may contain the other.
- Both parent directories must already exist as real, non-symlinked directories inside the root; the tool never creates intermediate directories.
- Nested moves write schema-2 journals that additionally bind the source and destination parent directory identities (device/inode). Every preflight, the post-move check and recovery re-verify both parents; a replaced parent refuses the move or the restore. Top-level moves keep writing schema-1 journals without parent identities, so earlier journals and builds remain compatible; older builds refuse schema-2 journals (fail closed).
- Podfile rewrite remains the single literal `pod 'Name', :path => '<source>'` declaration; podspec filename and module name unchanged. Durable intent journal before the no-replace rename, recovery and reopen semantics as in Task 4b. Native panel labels switch to directory fields in move mode and disclose the nested profile.

## Limits
- No cross-volume moves (rename refuses), no intermediate directory creation, no podspec file rename or logical rename in the same transaction, no other Podfile/podspec/project reference updates. Directory move and Podfile update are not one atomic commit. No CocoaPods/Ruby execution or build acceptance.

## Evidence
- RED: 2 new `PodNestedMoveTests` failed with `.invalidJournal` against the top-level-only validator.
- GREEN: both pass with the existing 8 Pod tests (10 total). Covered: refusal of missing destination parent, destination inside source, 5 components, `..`, empty component, absolute path, trailing separator, case-only change; replaced destination parent refuses confirmation with no journal or move; nested apply, schema 2, reopen summary and exact restore; replaced original parent refuses restore and leaves the moved tree in place, then restore after the original parent returns; top-level journals stay schema 1 without parent fields.
- Mutation check: removing the parent re-verification makes both tests fail; restored.
- Full regression: `rtk proxy swift test` passed 379 tests (330 Core in 442.406s + 49 App in 21.627s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (37.75s), local ad-hoc signing and Info.plist check at the same production revision. Author self-review only; no GUI acceptance. No real CocoaPods/Ruby execution.
