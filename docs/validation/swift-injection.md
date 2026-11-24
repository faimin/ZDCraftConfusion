# Swift file-scope injection validation

## Implemented boundary

- Local deterministic Swift candidate generation; seed and complexity recorded in provenance. No model/API calls.
- Preserve original UTF-8 bytes and append a private enum with 1–16 uncalled private static functions using only integer literals and wrapping arithmetic; no imports, stored state, calls or initializers added.
- Compiler parse original and candidate in private copies. Reject malformed/oversized/non-Swift input, unsafe relative paths and any preexisting reserved injection prefix. Input maximum 1,000,000 bytes; generated result stays within the existing 1 MiB candidate ceiling.
- Explicit single scanned-file selection, snapshot hash check, regular-file bounded read, Diff review, independent risk acknowledgement, existing `CandidateApplication` backup/journal/restore. No automatic application or project execution.
- Seeded ratio plan selects 0–100% of unique eligible Swift paths, rounding up; optional literal path-prefix exclusion, stable ranking independent of input order. Planning does not generate/apply files in bulk; each path still needs review. Invalid ratios/unsafe paths reject the plan.
- View lifecycle/reset cancels generation and suppresses stale results. Scan changes invalidate displayed results.
- Shared Swift compiler admission now queues at most 32 waiters, retains one active process and permits cancellation while waiting. Previously parallel modules failed immediately with an unrelated configuration error.

## Evidence (2026-11-24)

- New Core tests initially failed to compile because `SwiftInjection` did not exist; three generation/invalid-input/apply-restore cases then passed.
- New App snapshot test initially failed because `InjectionPanelModel` did not exist, then passed. Generation leaves original bytes untouched and stale scan input clears previous candidates.
- Fixed synthetic standard-library program compiled and executed before/after maximum-complexity injection, both exit 0 and stdout `42\n`. Separate application fixture restores exact original bytes.
- Full initial suite exposed shared compiler admission contention: seven Core and four App issues. Queued admission fixed contention; old busy-refusal test then failed as expected and now verifies cancellation of a queued check and the active child instead.
- Ratio-plan test first failed because `SwiftInjectionPlan` did not exist, then passed; selection order, filtering, 0/100% and invalid inputs covered.
- Final `rtk proxy swift test`: 202 Core + 17 App = 219 passed.
- `rtk proxy bash scripts/build-app.sh`: passed, local ad-hoc signed app only; not notarized or manually GUI-accepted.

## Not complete

This is append-only file-level Swift injection, not syntax-tree-guided insertion into types/methods, regex/symbol filters, batch generation/application, Objective-C injection or full original-module equivalence. Parser success is not symbol resolution, project build or behavior preservation for arbitrary projects. A reserved-name collision across files or source-scanning/macros can observe added declarations. The synthetic behavior fixture is not a universal proof. Existing URL-level application/restore race limitations remain; no hostile-process atomic path guarantee.

Independent review of generator/UI/application/permit changes found no actionable defect. Deferred test gap: immediate cancellation of the queued task may occur before admission; deterministic admission/handoff/cancel-release race tests remain desirable. Ratio planning was subsequently self-reviewed and full-suite verified, not covered by that independent review.
