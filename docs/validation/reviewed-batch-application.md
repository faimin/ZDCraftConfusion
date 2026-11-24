# Reviewed candidate batch application

## Delivered boundary
- AI/Flutter candidate panels expose an explicit “review all candidates” action. Every candidate must have a passing syntax result bound to its replacement hash and Swift/Dart language. A single missing result blocks the whole request; failed candidates are not silently dropped.
- Approval retains exact original/replacement bytes and per-file provenance. Each file has an expandable comparison and hashes; the final risk toggle is default-off.
- Limits: 1–200 files, 1 MiB per original/replacement, 32 MiB combined preview bytes. Canonically case-folded duplicate paths are rejected. Existing single-file API remains available.
- Single/batch preparation shares the actor's authorization slot. Confirmation consumes approval before suspension. Root device/inode and current source hashes are checked through existing bounded commit path.
- All originals are backed up before commits. This is a recoverable sequential transaction, not an all-files atomic operation. A failed commit may leave partial changes; the existing recovery panel lists the persisted journal.
- Source-context guard runs before preparation and confirmation. Reset invalidates UI authorization and rejects stale confirmation.

## Validation (2026-11-24)
- RED: Core test compilation fails because batch gate APIs are absent; App test compilation fails because batch panel APIs are absent.
- GREEN before independent review: `rtk proxy swift test` → 205 Core + 18 App = 223 tests passed.
- Independent review identified a shared recovery defect: matching bytes at a replacement root could receive original backups. Regression reproduced both directory and symlink substitution RED; schema-2 journal now stores root device/inode and verifies it before preflight and each restore write. The original directory can be put back and recovered normally. Schema-1 logs remain inspectable/discoverable with backups untouched, but unbound automatic restoration is refused; recovery UI explains this compatibility restriction.
- Final `rtk proxy swift test` (300-second harness limit) → 207 Core + 18 App = 225 passed. An earlier invocation hit its 120-second harness timeout after Core passed and before App completion; that run is not counted as full success.
- `rtk proxy bash scripts/build-app.sh` → release build and Info.plist verification succeeded, existing local ad-hoc signature replaced. Not notarized.
- `rtk git diff --check` → clean.
- Fixtures use isolated temporary directories. Mixed Swift/Dart bytes apply and restore exactly. Missing/stale/wrong-language results, empty/oversized count, duplicates, invalidated approval and repeat confirmation are rejected. An external edit to the second file prevents all writes. Injected second-commit failure is discoverable after reopening storage and restores both originals.

## Not claimed
No cross-file symbol/type/build/behavior verification. No automatic build scripts, arbitrary project execution, source transmission, models, credentials, user projects or remote writes were used in this validation. UI compilation and model tests are not manual GUI acceptance. Existing path-preflight/atomic-replace code is not a hostile-local-process TOCTOU guarantee. Full completion-roadmap scope remains open, including Swift/OC symbol tooling, Pod renaming, MLX, complete project validation, method-body/OC injection and real-model/GUI acceptance.

Deferred test strengthening from review: distinct 201-file/combined-byte boundary, two-file partial validation, cross-mode approval invalidation, simultaneous batch confirmation and deterministic suspended-preparation reset. Duplicate tests now supply matching validation rather than fail first on missing validation; broader Unicode equivalence remains to add.
