# Flutter candidate validation evidence

## Implemented scope

The preliminary Core validator accepts default-empty candidate overlays. Each overlay must match an exact selected Dart path and original SHA-256, be unique, contain nonempty UTF-8 without NUL, and fit the 1 MiB per-file limit. Both original and effective source sets retain the 16 MiB total bound. Original files are still read and hash-checked even when overlaid. Analyze and test receive separate private copies, never the source root.

Results carry the manifest SHA-256 and original/effective SHA-256 dictionaries for every selected source. Unselected checks report `notRequested`, including when the configured runtime is absent. These are input identities, not proof of semantics or permission to apply a candidate.

## Verification

- RED: `rtk proxy swift test --filter candidateOverlayIsCheckedPrivatelyAndBoundToResult` failed because the candidate argument/result evidence API did not exist.
- Initial GREEN: `rtk proxy swift test --filter FlutterProjectValidationTests` passed all 5 tests, including candidate bytes observed by a synthetic executable and unchanged original bytes.
- Full `rtk proxy swift test`: Core 260 + App 35 = 295 tests passed, including the invalid-input/no-execution matrix.
- Subsequent `rtk proxy swift test --filter FlutterProjectValidationTests`: all 6 passed, including the strengthened assertion that analyze mutation cannot contaminate test's candidate copy.
- Independent read-only static review: no findings.
- `rtk proxy bash scripts/build-app.sh`: production build, local ad-hoc signing, signature verification and Info.plist validation passed. Not notarized; no GUI acceptance implied.

## Unchanged execution gates

Only explicitly created synthetic shell fixtures were invoked, not Flutter. Dependency/package context, trusted execution consent, process-tree ownership and native UI integration remain open. Private working directories and `--no-pub` are not an OS sandbox or network prohibition. No MLX, downloads, provider requests or user-project writes were added.
