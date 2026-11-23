# Standalone Swift candidate type checking

## Scope
- Explicit candidate-list action runs `xcrun swiftc -frontend -typecheck` against one private temporary copy, not the user's project. No build scripts, package resolution, user search paths or source execution. The temporary module cache is removed with the private directory.
- Supported input is deliberately narrow: standalone standard-library Swift. Any substring `import`, `macro`, `@`, `#`, backtick or Unicode escape introducer is conservatively unsupported, including matches inside comments and strings. This is not a syntax-aware dependency detector; false refusals are intentional. No project-wide type, build, link or behavior guarantee.
- Result binds SHA-256 and uses a distinct result type, never the parse-only application gate's authorization. UI displays it independently; it neither fills syntax results nor enables application. Reset cancels and clears both kinds of validation.
- Shared compiler permit prevents overlapping parse/typecheck processes. Input 1 MiB, output 64 KiB, per-process typecheck deadline 60 seconds. SDK and compiler probes have their own same deadline, so this is not a 60-second whole-operation deadline. Toolchain chosen by system xcrun; environment overrides are not inherited. Compiler probing now also uses a sanitized environment for parse-only validation.
- This is process isolation and restricted compiler invocation, not an OS security sandbox. Only the trusted installed compiler/system toolchain is invoked. No arbitrary project compiler or plugin paths supplied.

## Evidence
- Feature/API absence tests RED before implementation; actual compiler distinguishes valid standalone code, parse-accepted type mismatch and typecheck failure. Unsupported dependency/macro surface is checked before attempting missing compiler; cancellation and size rejection covered.
- Real compiler initially failed without explicit SDK; after SDK resolution, private cold module-cache typechecking exceeded original 15s deadline. With explicit SDK and 60s typecheck deadline, real checks pass. Parse-only deadline stays 15s.
- Shell fixture verifies timeout reaps direct process and removes source/cache directory. App test verifies unlisted candidates cannot be checked, typecheck pass does not set syntax/application approval, and reset clears results.
- `rtk proxy swift test`: **170 Core + 9 App = 179 passed**.
- `rtk proxy bash scripts/build-app.sh`: release package succeeded, local ad-hoc signed, not notarized. No user project changes, model requests or downloads.

## Remaining
- Imports/project dependencies/macros, cross-file checks, project build/type/behavior verification, structured diagnostics and GUI manual acceptance remain open. Results are not checkpointed and resumed candidates must be revalidated.
