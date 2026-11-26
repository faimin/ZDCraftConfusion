# Flutter project validation execution ledger

Approved scope: roadmap item 7. Work in existing feature branch; no MLX, downloads, real-project script execution or network calls authorized.

## Implementation decision
Prepare a bounded private copy of the selected Dart snapshot and pubspec, check each file hash and the manifest, and report missing runtime distinctly. A future explicitly authorized trusted-tool execution may use `analyze --no-pub` and `test --no-pub`. These flags do NOT establish offline/network isolation or sandbox project/test code. Do not wire execution into native UI until consent, dependency context and process-tree cleanup are implemented. Copy-only preparation is not dependency-bearing Flutter acceptance.

## Current task
- [x] Missing-runtime test RED on missing API, then GREEN.
- [x] Stale-file test: compilation exposed helper scope error (`project` not passed); corrected helper to accept full project and perform checks before runtime availability. Focused result passed.
- [x] Bound selected-source copy to 1000 files / 16 MiB, 1 MiB each, plus separate 64 KiB/hash-bound manifest, nested paths; executable fixture checks private cwd/no relative source writes.
- [x] Full suite, review, release verification and evidence before commit: review contamination/collision findings reproduced RED and fixed; focused 4 passed; final Core 258 + App 35 = 293 passed; production/ad-hoc signing/Info.plist passed.

No real Flutter invocation has been performed. Dependency resolution, package-config/cache transfer, trusted tool selection, real dependency-bearing fixtures and descendant lifecycle remain open; do not claim these complete.
