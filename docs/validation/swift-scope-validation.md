# Swift multi-file scope validation

## Implemented
Explicit AI candidate-panel action checks all files in the supplied scan snapshot, with all candidates overlaid, as a single independent Swift standard-library module. Files remain separate: merging them would change private/fileprivate visibility. The scope is shown as paths with effective digests; evidence retains original/effective hashes and root device/inode. No project source is written or executed.

Limits: 1–200 files, 1 MiB original/effective file, 16 MiB effective source total, 64 KiB compiler diagnostic output and 60 seconds per owned process. Compiler actions share bounded cancelable serial admission with existing syntax/typecheck validation. Private staging, SDK lookup, sanitized environment, process reaping and deferred cleanup follow existing checking boundaries.

All snapshot files must be Swift. Imports, `@`, `#`, Unicode escapes, backticks and `macro` are conservatively refused even in comments/strings; no dependency/macro/plugin resolution or project build settings. The command uses `-parse-as-library`, so top-level executable statements are not supported. Compiler unavailable/timeout/unsupported are distinct from passing. Fresh bounded original reads are required before compiler launch and again before compiler results are published. Duplicate scope/candidates, unlisted candidates and incorrect original hashes are refused.

The result is separate from syntax approval and never authorizes application. Reset cancels the action and clears evidence; new generation or any single/batch application attempt invalidates it. Like other snapshot evidence, external edits after completion can make it historical; no filesystem watcher or continuous freshness claim.

## Evidence, 2026-11-24
- Missing Core/App APIs observed as RED before implementation.
- Real compiler accepts a two-file fixture with shared types and separate same-name private declarations; removing the type in one candidate fails because unchanged context still references it. User source bytes remain unchanged.
- Isolated executable fixtures verify mutation during compilation prevents evidence publication, timeout reaps the child and removes private staging. Tests also cover stale source, duplicate scope/candidates, unsupported imports, missing runtime, aggregate rejection and pre-cancellation.
- App regression verifies separate evidence does not become syntax/application approval. Independent review found stale evidence surviving failed application; conflict reproduction RED→GREEN now clears it before both single and batch attempts.
- Final `rtk proxy swift test`: **210 Core + 19 App = 229 passed**.
- `rtk proxy bash scripts/build-app.sh`: release build, ad-hoc signing and plist verification succeeded; not notarized.
- Independent review found no other confirmed issue. Deferred strengthening: explicit 200/201 and 1 MiB/16 MiB boundaries, active cancellation/queued permit handshake, multiple simultaneous overlays, unlisted/mismatched candidate tests and suspended App reset.

## Remaining scope
Not Xcode/SwiftPM/project build or behavior validation; no imported-framework support, automatic build scripts, symbol index/refactoring, OC tooling, MLX inference or real model/GUI acceptance. No source uploads, dependency downloads or real user-project transformations performed. Native UI compiles and model tests pass; manual GUI verification remains open.
