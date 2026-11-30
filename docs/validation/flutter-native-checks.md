# Flutter native private-copy checks (2026-11-30)

Native entry for the existing Core one-shot `FlutterExecutionConsentGate` (see `flutter-execution-consent.md`).

## Behavior
- `FlutterCheckModel` (App): absolute Flutter executable path only (no PATH search or SDK download), explicit analyze/test toggles. Preparation runs the Core preflight (no command), then the Flutter panel shows a sheet with executable, project root, checks, pubspec digest, copied file count and the Core execution warning, plus an explicit trust toggle.
- Acknowledgement is checked in the model before calling the gate, because the Core confirmation consumes the approval either way. Editing the path or toggles, reset, snapshot change or panel disappearance revokes the pending approval; a consumed or revoked approval cannot run. Results show analyze/test status only; the project is not modified.

## Limits
- Original reviewed sources only: AI candidate overlays are not passed from the refactor panel. `--no-pub` is not offline/sandbox enforcement; only the direct child process is owned (no descendant lifecycle). No dependency context. No real Flutter SDK invocation in tests, no GUI acceptance.
- Pod logical rename now warns that CocoaPods looks up `<new name>.podspec` under `:path`, so leaving the filename unchanged breaks `pod install`; podspec file rename remains unimplemented.

## Evidence
- The model was implemented before its tests were run, so no separate RED was observed. Substitute mutation check: removing the acknowledgement guard makes the test fail (command invoked, approval consumed); restored byte-identical.
- 2 `FlutterCheckModelTests` with a synthetic executable recording invocations: relative path refusal, empty checks refusal, no command before confirmation or without acknowledgement, single invocation with `analyze`, consumed approval cannot rerun, configuration edit and reset revoke approval with zero invocations.
- Full regression: `rtk proxy swift test` passed 383 tests (331 Core in 458.770s + 52 App in 22.113s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (38.55s), local ad-hoc signing and Info.plist check at the same production revision. Author self-review only.
