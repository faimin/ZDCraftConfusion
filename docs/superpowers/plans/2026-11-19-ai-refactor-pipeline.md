# AI Refactor Pipeline Implementation Plan

> Current-session execution, continuous TDD, per-deliverable commits. Implements approved functional design §5/6/10; not a claim of complete language-semantic parity.

## Goal and constraints
Connect explicitly selected source snapshots to an explicitly selected backend, retain bounded output and provenance, create ChangeSet candidates only. Never apply automatically. Cloud source transmission requires a UI confirmation naming provider, endpoint and exact files. Fixed test prompts are not source authorization. No fallback provider, no automatic retry on malformed code.

## Task 1: Candidate extraction and provenance
Files: Core `Transformation/RefactorCandidate.swift`, tests.
- RED: accept plain UTF-8 or a single full fenced code block; reject empty, multiple fences, surrounding prose with fences, NUL, oversized output. Preserve original hash and provider/model/template identity in candidate metadata; do not store full prompt.
- GREEN: exact-byte replacement candidate. Syntax validation remains separate and defaults unverified; extraction is never advertised as syntax or semantic validation.
- Full suite, focused commit.

## Task 2: Sequential cancellable generation coordinator
Files: Core `Transformation/RefactorCoordinator.swift`, tests with synthetic backend.
- Explicit file list and snapshot hashes consumed; verify current source before sending; no symlink following; only text UTF-8 within budget. Queue sequentially initially (bounded concurrency 1), preserve failures per file and cancellation without apply.
- Bounded response, require terminal generation event, extract candidates, attach provenance. Source content/prompt excluded from default logs.
- Tests: two files, mid-stream failure, stale hash blocks network, cancellation stops queue, output limit.
- Full suite, focused commit. Weighted scheduler and token-aware language chunking separate follow-up.
- Review fix: aggregate candidate retention defaults to 32 MiB; stop transmitting queued files after budget exhausted. Test three individually bounded files whose combined candidates exceed budget.

## Task 3: Diff and user application
UI: explicit scope selection and provider selection; separate consent sheet before any source transmission; render original/replacement and unverified status. Existing ChangeStore previews and confirmation apply/recover transaction.
- Tests and fixture end-to-end generate → preview → confirm → apply → restore hashes; never modify real user projects in agent tests.
- Syntax validation hooks must block unverified automatic batch application; no semantic-safe claims from text extraction.
- Current slice: immutable `SourceTransmissionConsent` binds provider configuration, snapshot and exact selected paths. `RefactorConsentGate` consumes each approval once, before awaiting generation; cancellation is checked before consuming. Tests pin one-shot, unknown ID, invalid/empty scope and candidate → preview → apply → restore on synthetic fixtures. UI application remains blocked until syntax validation is implemented; previews load one bounded original file at a time.

## Follow-ups
Git NUL-safe incremental selection, language-aware chunking and compiler validation, retry/backoff/scheduling and persistent per-file checkpoints are required before AI phase completion. This plan does not remove them from final scope.

## Task 4: Swift parse-only validation
- `SwiftSyntaxValidator` actor: `validate(_ candidate: RefactorCandidate) async throws -> SyntaxValidationResult`; results bind replacement SHA256, distinguish passed/failed/unsupported/unavailable/timedOut. Uses `/usr/bin/xcrun swiftc -frontend -parse` on a fixed private temporary filename, no project build scripts, plugins, arguments or source execution. Output discarded to avoid retaining diagnostics with source text. Limit 1 MiB, timeout 15s, cancel owned process, cleanup private file/directory on all paths.
- Tests first: real valid Swift; invalid Swift; type-invalid but parse-valid source; non-Swift unsupported; unavailable tool; input limit; precancel; timeout and active cancel synthetic owned process.
- UI explicit selected-candidate parse button, request freshness/reset guards, no application yet (parse success not semantic safety). Full test suite/build, independent review, commit.

## Task 5: Explicit single-candidate application
- Core `CandidateApplication` actor wraps shared ChangeStore. prepare(root:candidate:validation:) requires passed status and exact replacement SHA256, performs bounded preview, returns immutable approval with original/replacement. confirm(id:) consumes once before write; discard(id:) conditional; one in-flight preparation/commit, rejected concurrent requests. ChangeStore rechecks original hash at apply time and creates recoverable backup/journal.
- Tests RED/GREEN: absent/failed/mismatched validation blocked, preparation does not write, dismissed/unknown approval blocked, one-shot apply and exact restore, external edit after preview stops apply, duplicate confirmation cannot commit twice.
- UI only apply the currently previewed candidate from the same generation/root; separate confirmation sheet includes original/replacement, exact path and both hashes; checkbox acknowledges type/build/behavior unverified. No automatic batch apply; commit cannot be cancelled by generation reset. Record transaction ID and expose existing task/recovery panel via shared ChangeStore. Tests use temporary fixtures, never real user projects.
