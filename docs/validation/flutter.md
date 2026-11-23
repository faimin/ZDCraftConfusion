# Flutter scoped candidates and Dart parsing

## Implemented
- Flutter panel recognizes a deliberately restricted block-mapping YAML profile: plain lowercase package name and canonical dependencies/flutter/sdk: flutter. Reject duplicate root/dependency keys, flow collections, anchors/tags, tabs, odd indent, indentation jumps/scalar children, sequences/multiline scalars and unrecognized Flutter SDK properties. This is recognition, not a complete YAML parser or validation of every pubspec field; common assets lists, path/git dependencies and quoted names are intentionally unsupported.
- Scope is an immutable subset of the user-scanned snapshot: Dart paths below lib/test/integration_test; excludes generated/.dart_tool/build directory components and .g.dart/.freezed.dart suffixes. This heuristic is not universal generated-code detection. No new scan beyond chosen snapshot, no automatic dependency resolution or native file inclusion.
- Reuses existing independently confirmed cloud/GGUF candidate generation and preview. Flutter manifest hash is checked before remote/local gate execution; changed/deleted/symlink manifest refuses the operation. This is preflight, not a lock through every later file request. Inspection results use a generation token invalidated by snapshot change/disappearance.
- Explicit trusted Dart runtime absolute path permits candidate parse checks via `dart format --output=none -- <private-copy>`. Private 0700 directory/0600 source; sanitized environment, analytics suppression hints, 1 MiB input/64 KiB output/30s process deadline. No analyzer, pub get, build, runtime execution of candidate, or project configuration. The runtime itself is trusted, not OS-network-sandboxed; SDK wrappers may have behavior outside the app's control. Prefer direct installed dart-sdk/bin/dart.
- Dart candidates cannot use the Swift-only application UI even after formatter parsing passes. Full Dart application and project verification require subsequent implementation, not a relabelled Swift pass.

## Evidence
- Core fixture tests canonical manifest/scope/hash mutation, missing/ambiguous/non-Flutter/flow/anchor/malformed dependency profiles and symlink manifest refusal.
- Owned-process shell fixture verifies exact no-write arguments, pass/failure/unsupported/unavailable results and temporary source cleanup. No raw diagnostics/source retained in result.
- Located existing Flutter 3.44.9 PATH installation. Direct cached Dart binary on isolated synthetic files: valid source exit 0; broken source exit 65 with parser diagnostics. No downloads, pub commands or user source. Real checks were CLI smoke tests, not an automated portable real-runtime unit test.
- Independent review findings fixed: malformed dependency recognition (regression RED→GREEN), manifest preflight wiring, late inspection generation and accurate generated-code wording. App lifecycle source-context mutation race coverage remains incomplete.
- Final `rtk proxy swift test`: **192 Core + 13 App = 205 passed**.
- `rtk proxy bash scripts/build-app.sh`: successful ad-hoc release package. GUI runtime selection/Flutter scope/consent flow not manually verified.

## Remaining
General YAML parser/profile expansion, analyzer/Flutter checks in explicitly authorized isolated project copies, validated Dart application/restore, project build/behavior fixtures, cross-file symbol handling, robust per-file manifest binding and GUI acceptance. This is not completed Flutter parity or full-app completion.
