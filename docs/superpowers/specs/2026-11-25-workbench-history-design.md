# Workbench history and recovery design

## Intent

Make the existing local job history and recovery area usable as one bounded workbench without implying a cross-process job system. Users should be able to find recent jobs, inspect sanitized metadata, and enter the existing explicit recovery flow without source bytes or credentials appearing in the history UI.

## Goals

- Add bounded, deterministic history filtering by tool, status, and project label.
- Show a selected job's ID, tool, status, timestamp, and project basename only.
- Keep history and recovery lists scrollable and usable in a finite window.
- Preserve existing `JobStore` 1,000-record safety boundary and diagnostics behavior.
- Keep recovery, restore, delete, and version switching as explicit separate actions.

## Non-goals / anti-goals

- No cross-process locking, durable background execution, automatic resume, or new source persistence.
- No path expansion, credential display, source preview, or implicit restore.
- No claims of full job orchestration or GUI acceptance until manually exercised.

## Approaches

1. Replace `JobStore` with a new database: rejected because it expands storage migration and locking scope without helping current recovery safety.
2. Add a large app-only dashboard model: rejected because filtering and bounds would diverge from the actor's storage contract.
3. Extend `JobStore.history` with a bounded query value and keep presentation state in `WorkbenchModel` (chosen). This preserves the existing store boundary and makes the UI independently testable.

## Design

`JobHistoryQuery` carries optional lowercased tool/status/project-label filters and a maximum result count capped at 1,000. `JobStore.history(query:)` reads the existing records, applies filters to metadata only, sorts by updated time and UUID, and returns at most the requested count. Invalid limits fail closed. `WorkbenchModel` owns query state, selected record, and refresh errors. `WorkbenchView` renders a filter bar, bounded history list, sanitized detail panel, and existing recovery/version-switch controls. Existing job writes, recovery journals, and checkpoint stores remain unchanged.

Success is focused Core/App tests, full regression, release build, and a documented lack of manual GUI/sandbox evidence.
