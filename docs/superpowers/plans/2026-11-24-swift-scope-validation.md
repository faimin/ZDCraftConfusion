# Swift multi-file scope validation

Execute inline under approved completion roadmap and functional design §5–6. Continue existing feature branch. No new dependencies or project script execution.

## Design and limits
Compile-check the explicitly displayed Swift snapshot scope with candidate replacements overlaid in private files, preserving file boundaries. Use one standard-library-only module, no imports/macros/plugins or project settings. This is not Xcode/SwiftPM project validation or behavior verification. A separate immutable result binds sorted path/original/candidate digests and root identity. Never replace syntax approval or inherit application permission. At most 200 files, 1 MiB each and 16 MiB effective sources; reject invalid/duplicate/out-of-snapshot candidates and stale originals before running any compiler. Bounded processes, shared compiler permit, cancellation and private cleanup reuse existing patterns.

## Tasks
1. Core TDD: add real cross-file success and broken-reference failure; reject stale source, duplicate scope/candidate, dependency surface, size and pre-cancellation. Implement `SwiftScopeValidator.validate(snapshot:candidates:)` and separate result. Tests first must fail for missing API.
2. App TDD: explicit validation action stores result only for current token; reset clears/cancels. Show scope paths and result separate from parse/manual application. Full suite and packaging.
3. Independent review; fix important findings with RED→GREEN. Record evidence and focused commit.

## Review focus
Unchanged context files included; original digest freshness before/after compiler; candidate path/original binding; no project flags/macros; byte/count bounds; cancellation cleanup; no inherited authorization or stale UI success.

## Ledger
- Ruling: standard-library-only scope validation rather than execute project build scripts implicitly — existing approved safety boundary; costs imported/dependency-bearing project coverage and is explicitly not full completion.
- Ruling: preserve files separately instead of concatenate — private/fileprivate visibility differs when merged; costs one multi-source compiler action.
- Task 1 complete: three Core tests, real compiler and mutation/timeout fixtures; no user-source writes.
- Task 2 complete: explicit action/evidence UI, reset/cancel and generation/application invalidation; App test.
- Task 3 complete: independent review found stale evidence after failed apply; regression RED→GREEN, clear before any confirmation attempt. Full suite 210 Core +19 App passed; release packaged.
- Deferred minors: explicit count/per-file/aggregate boundaries, active cancellation/admission handshake, multi-overlay, unlisted/hash binding and suspended reset tests (see validation record). No other confirmed finding.
