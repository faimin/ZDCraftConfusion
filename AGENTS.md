# Repository Guidelines

## Project Structure & Module Organization

This workspace holds Craft Anything metadata and a Swift 6 native macOS foundation for `confution-3.0`. Full AI/refactoring/obfuscation capabilities remain planned; do not claim complete parity.

- `Package.swift`, `Sources/ConfutionCore/`, `Sources/ConfutionApp/`: domain services and SwiftUI app.
- `Tests/ConfutionCoreTests/`: Swift Testing tests using isolated temporary directories.
- `scripts/`: build and verify the local ad-hoc signed `.app`.
- `docs/`: approved design, plans and validation records.

- `craft.json`: project request, local reference target, configuration, and execution status.
- `feed.json`: recorded user requests and workflow events.
- `usage.json`: recorded execution time and usage totals.
- `inbox/build-progress.json`: progress tracking state.
- `build-activity.log`: execution diagnostics.
- `reference/`: investigation evidence, screenshots, Ghidra projects and analysis samples; never bundle these into the app.

Treat workflow records as tool-managed state. Change them only when the task requires it, preserving existing keys and schema versions.

## Build, Test, and Development Commands

Run from this directory (Swift 6+, macOS 15+):

```sh
rtk proxy swift build
rtk proxy swift test
rtk proxy bash scripts/build-app.sh
rtk proxy open dist/Confution.app
```

The app is locally ad-hoc signed, not notarized. No Xcode project is required.

Validate edited JSON files individually:

```sh
rtk proxy python3 -m json.tool craft.json
rtk proxy python3 -m json.tool inbox/build-progress.json
```

These commands check JSON syntax; they do not validate application behavior. Document actual build and test commands when application scaffolding is added.

## Coding Style & Naming Conventions

Preserve the existing two-space indentation, key spelling, and value types in JSON. Avoid unrelated changes to logs or generated state.

For future Swift code, use four-space indentation, `UpperCamelCase` for types, and `lowerCamelCase` for members. Prefer filenames matching their primary type. No formatter or linter is currently configured.

## Testing Guidelines

Use Swift Testing via `rtk proxy swift test`. Write failing behavior tests before implementation; filesystem tests must use isolated fixtures, never real user projects. No coverage threshold is configured. For metadata changes validate each edited JSON individually.

## Commit & Pull Request Guidelines

Git is initialized. Use concise Conventional Commits subjects and make verified, focused commits; never invent historical timestamps. Keep build products, investigation samples, local workflow state, credentials and model weights untracked. Pull requests should explain the change, link related issues when available, and record validation results. Include screenshots for UI changes.

## Configuration & Agent Instructions

Keep credentials, provider tokens, and model binaries out of tracked files. Treat the local reference path in `craft.json` as machine-specific. Follow `/Users/Zero_D_Saber/.codex/RTK.md`: prefix shell commands with `rtk`, using `rtk proxy` for unsupported commands.
