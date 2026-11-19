# AI candidate pipeline validation

## Current scope

Core candidate extraction accepts plain text or one fenced source block and rejects ambiguous fences, NUL, empty and oversized output. Provenance retains provider UUID, model, template version and original hash without storing complete prompts. Syntax and semantic validation are explicitly **unverified**.

Sequential coordinator consumes explicit scanned paths, revalidates current source hashes before invoking the selected backend, bounds per-file input/output and returns per-file failures without writing source files. No provider fallback. Caller must obtain explicit source-transmission consent; no UI currently invokes this coordinator.

## Evidence

- Candidate RED: missing types; GREEN 58 tests.
- Coordinator RED: missing coordinator; GREEN 60 tests.
- Additional truncation/output-limit and pre-cancel queue regressions: full suite **62 tests / 14 suites passed**.
- `rtk proxy bash scripts/build-app.sh` succeeded.
- All generation uses synthetic backend and isolated project fixtures; no real source uploads or user project edits.
- Independent pipeline review found missing aggregate retention budget. Added default 32 MiB total retained replacements; after exhaustion remaining files are not transmitted. Failing aggregate test → fix → **63 tests / 14 suites passed**. Also reject invalid/overflowing limit parameters.
- Language-aware chunking, syntax/semantic checks, Diff/consent/apply UI, scheduling/retry and Git incremental selection remain unfinished.

## Source consent and side-by-side preview

- Added immutable single-use approval binding scanned project, exact selected paths, provider endpoint/protocol/model. Unknown, duplicate, empty or discarded approvals fail before generation.
- Full AI panel now offers explicit file selection and a source-transmission confirmation sheet; the confirmed settings are rechecked before reading the provider credential. Candidate/original side-by-side view does not provide an Apply action.
- Synthetic fixture test verifies generation leaves bytes unchanged, ChangeStore preview matches exact originals/replacements, and explicit test-only apply/restore returns original hashes. No user project modified or source uploaded.
- `rtk proxy swift test`: **65 tests / 15 suites passed**; release packaging succeeded.
- UI only build-verified; source consent visual/keyboard/manual validation and real provider generation remain unverified. Independent review in progress. This is not full Diff, compiler validation, or full AI phase completion.
- Review fixes: preparation epochs prevent old approvals resurfacing after reset; conditional discard cannot remove a newer approval; preview request IDs guard success and failure. Original preview now uses bounded reads plus aggregate retention limits. Core regressions and suspended UI-model reset tests pass: **67 Core + 2 App tests (69 total)**. Reverse preview-completion order test remains to add; manual UI still unverified.

## Swift parse-only validation

- Explicit per-candidate syntax check now invokes `xcrun swiftc -frontend -parse` using a private 0700 directory / 0600 fixed-name source file, at most 1 MiB. No source execution, project build script, custom compiler arguments or macro plugin loading is requested. Compiler diagnostics are discarded rather than saved with source text.
- UI distinguishes parse passed/failed, unsupported language, unavailable compiler and timeout. Results bind the replacement hash; reset clears results and cancels the owned task. Apply remains unavailable; parse success does not establish type correctness, project build success or behavior preservation.
- Real compiler tests cover valid Swift, malformed Swift and parse-valid/type-invalid Swift with an unresolved import. Tests also cover unsupported language, absent tool, failing launcher availability, input limit, pre-cancel, timeout, in-flight cancellation, process reaping and temporary source/directory cleanup.
- Independent review fixed tool-discovery failure classification and aggregate process concurrency. Global permit allows at most one validation/probe at a time; concurrent attempts fail safely rather than queue. Tool probe precedes parsing; later tool disappearance remains a possible generic failure classification.
- `rtk proxy swift test`: **71 Core + 3 App tests = 74 passed**. Release signed packaging succeeded; `git diff --check` clean. Live GUI interaction remains unverified.
- Lifecycle fixture initially used 150ms, which could expire before script startup on this machine; changed timeout to 1s. No real user source or cloud service used.

## Explicit single-file application

- `CandidateApplication` checks passed syntax and exact replacement hash, obtains a bounded original/replacement preview, then issues a one-shot confirmation. File hashes and paths are rechecked by ChangeStore before writing; original backup/journal remain recoverable.
- UI only prepares the currently previewed candidate, requires separate risk acknowledgement and confirmation, and shows exact path and original/replacement hashes. Parse success is not type/build/behavior validation. No automatic batch application or automatic project build commands.
- Generation/application and recovery share the workbench ChangeStore actor. Committing is not cancelled by generation reset; failures direct users to the existing task/recovery screen.
- Regression tests: missing/failed/mismatched syntax, no-write preview, dismissal, one-shot application, external modification conflict, exact restoration; UI model test uses a temporary fixture and real parser, verifies missing review/acknowledgement blocks writes.
- `rtk proxy swift test`: **74 Core + 4 App = 78 passed**. Swift parser UI tests serialized to respect the intentionally exclusive global parser permit. Signed release packaging and `git diff --check` succeeded. Independent review pending; no live GUI/manual acceptance or real user-project modification performed.
- Independent review found project-root replacement could redirect a confirmed write. Failing substitution test → root canonicalization and device/inode binding fix; substituted root is rejected before calling ChangeStore. Both isolated projects remain untouched. Additional simultaneous-confirmation test permits exactly one transaction.
- Final suite: **76 Core + 4 App = 80 tests passed**. Root identity check remains a preflight, not a defense against a malicious local TOCTOU attacker (same documented limitation as existing file checks).
