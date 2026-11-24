# Reviewed batch application implementation plan

> Execute inline with executing-plans and TDD under the already approved continuous completion roadmap.

**Goal:** Expose explicit, bounded multi-file candidate application without implying project semantic verification.
**Spec:** `docs/superpowers/specs/2026-11-19-confution-functional-design.md` §5–6.
**Architecture:** Extend the existing application actor with a distinct batch approval. Keep single-file callers compatible. The native panel reviews exact originals/replacements before one-shot confirmation; ChangeStore supplies backups and interrupted-transaction recovery.
**Constraints:** Swift 6/macOS 15; no downloads/uploads or real-project writes during validation. Continue on the existing feature branch as directed by the parent roadmap. At most 200 files, 1 MiB each, 32 MiB combined originals/replacements. Parse passes are not build/behavior passes.

## Review focus
- Missing/stale/wrong-language validation must block the entire batch.
- Duplicate/case-equivalent paths must fail before writes.
- New preparation, dismissal and repeated confirmation invalidate older approvals.
- External edits and root replacement must not redirect writes.
- Interrupted multi-file commits remain discoverable and recoverable, not falsely atomic.

### Task 1: Batch gate
- [x] Add Core tests for mixed Swift/Dart round-trip, validation mismatch, duplicate paths, stale approval, external edits and interrupted recovery.
- [x] Run `rtk proxy swift test --filter BatchCandidateApplicationTests`; expect missing API failure.
- [x] Extend `CandidateApplication` with `prepareBatch(root:candidates:validations:)`, `confirmBatch(id:)`, immutable batch previews and provenance; share one pending authorization slot with single-file approval.
- [x] Run focused tests and full suite; expect all green.

### Task 2: Native integration
- [x] Add App test for explicit batch acknowledgement, invalidation on reset, and exact multi-file restore.
- [x] Run focused test; expect missing API failure.
- [x] Add panel preparation/confirmation and a separate batch review sheet listing each original/replacement. Recheck source context before prepare and confirm. No implicit selection of failed/unvalidated candidates.
- [x] Run full suite and app packaging; record actual results and remaining full-product gaps.

## Execution ledger
- Baseline: 202 Core + 17 App passed on 2026-11-24.
- Pre-flight: Task 2 consumes Task 1 approval and gate; existing single-file API remains unchanged.
- Ruling: remain on `feat/foundation-hardening` per parent roadmap rather than create another worktree. No unrelated changes present.
- Final review: independent reviewer found one important shared recovery-root identity defect; fixed with directory/symlink RED→GREEN regression and schema-2 journal. Final suite 207 Core +18 App passed; release packaging passed.
- Ruling: preserve schema-1 journal inspection/backups but refuse automatic restoration without saved identity — cannot reconstruct original device/inode safely; costs automated recovery of legacy records, disclosed in UI.
- Deferred minors: boundary/Unicode/cross-mode/simultaneous-confirm/suspended-prepare test strengthening listed in validation record.
