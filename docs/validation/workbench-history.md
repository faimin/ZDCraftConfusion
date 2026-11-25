# Workbench history and recovery slice

Implemented a bounded `JobHistoryQuery` in `JobStore` and metadata-only history presentation in `WorkbenchModel`/`WorkbenchView`.

## Behavior

- Optional tool, status and project-basename filters normalize whitespace and case.
- Limits are fail-closed to 1…1,000 records; results sort by newest update and deterministic UUID tie-break.
- Existing unreadable records remain diagnostics; filter refresh surfaces a warning instead of silently hiding them.
- UI state stores only ID, tool, status, timestamp and project basename. Full project URLs are not retained in the presentation detail.
- Selection must be a member of the current filtered result; stale/out-of-scope records are rejected.
- History rows are scrollable, include timestamp and accessibility labels/selection traits, and empty results offer filter clearing.
- Existing recovery transactions and saved-candidate version switching remain explicit separate flows; no implicit restore or source display.

## Evidence

- RED: new Core query tests initially failed because `JobHistoryQuery` was absent.
- GREEN: 9 `JobStoreTests` passed; 2 `WorkbenchHistoryModelTests` passed after adding sanitized detail and stale-selection coverage; prior log export test also passed.
- A production build initially caught two UI integration errors (stale full-URL reference and result-builder brace/row modifier placement); both were corrected and focused App compilation passed.
- Final full regression passed: Core 247 + App 29 = 276 tests. Production release packaging also passed with local ad-hoc signing and Info.plist validation for `dist/Confution.app`. No manual GUI, VoiceOver or sandbox bookmark acceptance is claimed.

## Boundaries

This is not cross-process job locking, automatic resume, durable background execution, full job orchestration or source retention. The existing 1,000-record storage boundary remains in force.
