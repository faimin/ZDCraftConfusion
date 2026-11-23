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

## Manual candidate application update
- Syntax results now bind language as well as SHA-256; a default Swift pass cannot authorize Dart replacement. Both languages require matching parse result and explicit risk acknowledgment. Dart parsing remains formatter-only, not analyzer/build proof.
- Flutter manifest preflight runs again at application preparation and confirmation. Single-file application uses bounded current-file reads plus root identity checks through the commit path. Existing backup/journal restore applies to Dart unchanged.
- New Core apply/restore/language mismatch test and App changed-context refusal then apply/restore fixture: full **193 Core + 14 App = 207 passed**, release package succeeded. No real project writes.

## Remaining
General YAML parser/profile expansion, analyzer/Flutter checks in explicitly authorized isolated project copies, project build/behavior fixtures, cross-file symbol handling, robust per-file manifest binding and GUI acceptance. Manual parse-gated Dart application is not semantic validation. This is not completed Flutter parity or full-app completion.

## Queue context update
- Both remote and GGUF consent gates now forward an optional immutable context check to the coordinator. It executes before every attempted file; failure is fatal and stops later sends, never swallowed into ordinary per-file errors. App supplies the inspected Flutter manifest hash check.
- Regression changes manifest after first candidate and verifies second request never reaches synthetic backend (RED→GREEN). Full **197 Core + 16 App = 213 passed**, release packaged.
- This is per-file preflight before source read, not a lock across a network wait/retry or a persistent Flutter binding in saved checkpoint metadata. A resumed context still requires current inspection/confirmation; queued retries may outlive a later manifest edit. Stronger dispatch-time checks remain open.

## Isolated standalone analysis update
- Separate explicit Dart analysis action invokes selected trusted runtime with `analyze --fatal-infos -- <private-copy>`, own minimal pubspec and analyzer options, no project search paths/config/plugins. Lexically rejects import/export/part/augment/Unicode escape substrings, including comments/strings, to avoid external dependencies. This conservative profile is not Flutter project analysis.
- Result binds candidate SHA-256 and is separate from syntax/apply approval. Same 1 MiB/64 KiB/30s runner limits, cancellation and private temporary directory cleanup. Runtime trust and lack of OS network sandbox remain explicit.
- Shell fixture verifies command/private options, matching hash, refusal before tool invocation for dependency forms, and temp-source cleanup.
- Real cached Dart binary: synthetic valid file reports no issues; syntax-valid String-to-int assignment reports invalid_assignment, exit 3. No package downloads, real-source upload or project scripts. Checks do not imply full app behavior validation.
- Review found source suppression comments could mask diagnostics: lexical `ignore`/`@dart` markers now also unsupported (regression RED→GREEN). SDK analyzer launches its own child server; current owned runner only terminates/joins direct CLI. Timeout/cancellation does not join descendants or enforce hard memory bounds. UI discloses this limitation; full analyzer process-tree ownership remains open.
- `scripts/verify-dart-fixture.py --dart <trusted direct SDK dart>` verifies fixed synthetic original/candidate format-no-write, successful analysis, identical output 42, known type-error refusal, and exact restored SHA-256. Actual invocation against installed direct SDK passed. It never executes generated/user source. This is not a Flutter build or proof for arbitrary transformations.
