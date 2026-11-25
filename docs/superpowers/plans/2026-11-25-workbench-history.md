# Workbench History and Recovery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make bounded local job history searchable, inspectable, and usable alongside explicit recovery actions.

**Architecture:** Add a value-type query to `JobStore`, keep filtering inside the actor, and expose query/selection state from `WorkbenchModel`. Recompose only the recovery panel into a filter/detail/list layout; existing restore/version-switch APIs remain authoritative.

**Tech Stack:** Swift 6, Swift Testing, SwiftUI, existing Foundation actor/file storage.

**Spec:** `docs/superpowers/specs/2026-11-25-workbench-history-design.md`

## Global Constraints

- Swift 6+, macOS 15+, four-space Swift indentation.
- No MLX, model downloads, source uploads, paid requests, or implicit project writes.
- Preserve bounded no-follow storage reads and the 1,000-record history limit.
- History UI displays metadata only; no credentials or source bytes.

## Review Focus

- Invalid/zero/oversized limits fail closed — `JobStoreTests` query validation.
- Mixed-case/whitespace filters behave deterministically — query matching test.
- Corrupt records remain diagnostics, not fatal query results — filtered history test.
- Ties sort deterministically by UUID — ordering test.
- UI cannot expose full paths or source — App model/detail test.

### Task 1: Bounded query API

**Files:**
- Modify: `Sources/ConfutionCore/Jobs/JobStore.swift`
- Create/modify: `Tests/ConfutionCoreTests/JobStoreTests.swift`

**Interfaces:**
- Produce `public struct JobHistoryQuery: Sendable, Equatable` with `toolID`, `status`, `projectLabel`, `limit` and `init(...)`.
- Produce `JobStore.history(query: JobHistoryQuery = .init()) throws -> [JobRecord]`.

- [ ] Write tests for filtering, normalization, deterministic ties, bounded result count, and invalid limits.
- [ ] Run focused tests and observe the missing query API failure.
- [ ] Implement validation and metadata-only filtering inside `JobStore`.
- [ ] Run focused tests until green.
- [ ] Commit `feat: add bounded job history queries`.

### Task 2: Workbench model state

**Files:**
- Modify: `Sources/ConfutionApp/WorkbenchModel.swift`
- Test: `Tests/ConfutionAppTests/WorkbenchLogModelTests.swift` or a new `WorkbenchHistoryModelTests.swift`

**Interfaces:**
- Produce `historyQuery`, `selectedHistoryJob`, `historyError`, `refreshHistory()`, `selectHistoryJob(_:)`.

- [ ] Add failing model tests for query refresh, selection, and sanitized project label.
- [ ] Implement model state using existing `JobStore` actor calls.
- [ ] Run focused App tests and verify no source/path expansion is returned.
- [ ] Commit `feat: expose workbench history state`.

### Task 3: Recovery UI composition

**Files:**
- Modify: `Sources/ConfutionApp/WorkbenchView.swift`
- Modify: `Sources/ConfutionApp/WorkbenchLogView.swift` only if needed for shared filter styling.

- [ ] Add a filter bar, bounded `ScrollView`/`LazyVStack`, metadata-only detail panel, and empty/error states.
- [ ] Keep existing `VersionSwitchView` and transaction restore list explicit and scrollable.
- [ ] Build the app and run App tests.
- [ ] Commit `feat: make recovery history browsable`.

### Task 4: Full verification and evidence

- [ ] Run `rtk proxy swift test` in the background and record the actual result.
- [ ] Run `rtk proxy bash scripts/build-app.sh` and record package/signature/Info.plist result.
- [ ] Update `docs/validation/remaining-acceptance.md` and a validation note with limits and GUI evidence status.
- [ ] Run `rtk git diff --check` and inspect status.
- [ ] Request a focused review before final integration.

Implementation note: the review required a sanitized `WorkbenchModel.HistoryDetail` rather than retaining `JobRecord` in presentation state; this is the privacy boundary used by the final implementation.

Verification evidence: full `rtk proxy swift test` passed with Core 247 + App 29 = 276 tests. `rtk proxy bash scripts/build-app.sh` passed production build, local ad-hoc signing and Info.plist validation. Manual GUI/sandbox evidence remains intentionally absent.

## Self-review

The plan preserves existing storage/recovery boundaries, covers invalid input, deterministic ordering, corruption handling, privacy display, and finite-window reachability. It intentionally does not close cross-process job orchestration or manual GUI acceptance.
