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

## Refresh consistency follow-up

Actual regressions reproduced after adding isolated-storage initialization: recovery refresh left a selected record outside the new filter and cleared the visible corruption warning; selection accepted altered metadata with an existing ID. Both regressions then passed using a common history loading path and current-row selection resolution (4 focused App tests). Tests no longer read actual application-support history; production storage defaults remain unchanged. Removed the misleading presentation `projectRoot` property that always returned nil.

Failed history queries now clear old rows/selection and display fixed diagnostics; a new regression is included in the pending full run. Query/revision guards reject obsolete async results. Recovery refresh updates a read-only revision signal consumed by the saved-version view; application completion refreshes parent recovery data. This refresh does not recreate the view or invalidate active review/security scope. Outer scroll layout, stacked filters/details and fixed inner-list heights address finite-window reachability; actual native window/VoiceOver acceptance is still pending.

Full follow-up suite (`recovery-refresh-full.log`), production rebuild and independent review are pending. The earlier 276-test result is not evidence for these follow-up changes.

Independent read-only follow-up review completed with no important actionable findings. Reviewer explicitly did not run tests, inspect real application-support data or validate native resizing/scrolling/VoiceOver/sandbox behavior. Full suite and release rebuild still pending completion. `rtk git diff --check` passed.

Follow-up full regression completed successfully: `recovery-refresh-full.log` reports Core 247 + App 32 = 279 passing tests, including isolated storage, stale selection, corruption-warning preservation, current-row metadata resolution and failed-query clearing. Release rebuild remains pending; no GUI acceptance implied.

Follow-up release rebuild subsequently succeeded: production compilation, local ad-hoc signature replacement and Info.plist validation passed for `dist/Confution.app`. Not notarized; native GUI/VoiceOver/sandbox acceptance remains unverified.
