# Flutter private-copy checks (preliminary Core API)

## Evidence
- Missing API RED observed. Subsequent compile failures exposed helper scope and a non-Equatable error assertion; corrected, not counted as behavior validation.
- Focused 3 tests passed: missing runtime reports unavailable, stale snapshot source blocks before launch, synthetic trusted shell fixture observes nested private copy/no-pub arguments/private HOME/PUB_CACHE and cannot change source via relative copy writes.
- macOS `/var` versus `/private/var` fixture cwd comparison corrected to physical paths.
- Post-review full `rtk proxy swift test` passed Core 258 + App 35 = 293 tests. `rtk proxy bash scripts/build-app.sh` passed production compilation, local ad-hoc signing and Info.plist checks; not notarized or GUI acceptance.

## Review correction in progress
Independent review identified cross-check mutable-copy contamination and destination path collisions. Both reproduced RED: test saw analyze-modified source, and duplicate entries returned unavailable without refusing the copy. Corrections give test an independent freshly hash-checked copy, reject normalized/case-folded duplicate paths, and create source destinations without overwriting. All 4 focused tests and the subsequent full 293-test suite passed. Earlier full run Core 257 + App 35 = 292 predates these corrections.

## Exact limits
No real Flutter command has been run. This is not dependency-bearing Flutter acceptance: no package config/cache transfer or dependency resolution is implemented. `--no-pub` skips automatic pub acquisition but does not prevent SDK startup downloads, network in tests, or arbitrary writes by a trusted executable. Private cwd is NOT a sandbox. Only relative writes in the synthetic fixture were verified to remain private. Existing runner owns the direct child, not descendants. Native UI deliberately does not expose this API pending explicit execution consent, dependency context and lifecycle design.

Input copying is limited to 1000 selected files, 1 MiB each and 16 MiB total, each hash-bound; pubspec has a separate 64 KiB/hash check. This initial slice checked copied original inputs only; the later candidate-overlay extension is documented in `flutter-candidate-checks.md`. Neither is a complete project build or completion of roadmap item 7.
