# Git Incremental Selection Implementation Plan

Approved functional design §7/10. Execute inline, synthetic repositories only; no user-history rewriting or remote calls.

## Goal
Produce explicit changed-file scope for the same source-consent/candidate pipeline. Selection never uploads data automatically or changes Git state. Preserve separate staged/worktree semantics; do not use full working-tree contents while advertising a staged snapshot.

## Task 1: NUL-safe status parsing
- `GitStatusEntry` with index/worktree status, path, originalPath; `GitStatusParser.parsePorcelainV1(_ data: Data) throws -> [GitStatusEntry]` consumes `git status --porcelain=v1 -z --untracked-files=all` bytes.
- Tests first: spaces/newlines/tabs/Unicode, rename destination then source ordering, untracked, deletions, conflicts, invalid UTF8/truncated record, invalid status prefix. Cannot represent non-UTF8 filenames as Swift URL safely: explicitly reject, not lossy decode.
- No naive lines/shell concatenation, bounded record count/path bytes.

## Task 2: Read-only status runner
- Explicit executable arguments and working directory, no shell; bounded output, timeout/cancel and owned-process cleanup. Disable optional git locks, no fetch/hooks. Paths cannot become options.
- Real isolated git fixtures exercise staged, unstaged, rename, deletion, untracked and nested project selection. Report binary/deleted/conflicted entries without trying to transform them.

## Task 3: Incremental UI
- Working-tree scope initially: status rows and explicit selection, scan/hash current selected content, confirm source upload as usual. Staged scope and arbitrary selected base need separate blob extraction; remain visibly pending until implemented.
- Races/refresh invalidate approval; respect source privacy and existing restore mechanism. No blanket claims of incremental parity before all scopes verified.

## Implemented slice and rulings
- Tasks 1/2 and working-tree UI slice implemented; 87 tests pass plus signed package. Includes source-scope filtering and real temporary Git fixtures.
- Review finding: status may execute conversion filters. Current fail-closed preflight rejects any configured `filter.*`, including includes, before status. Filters/LFS and submodules still require safe dedicated support; no silent claim of parity. Repository config TOCTOU remains same non-adversarial-local-process assumption as file writes.
- Current Git snapshot uses latest queried status intersected with prior scan hashes; external source edits require a rescan and are rejected before upload. Staged/base semantics are not implemented.
- Follow-up: raw stage-zero blob reader and separate staged-text preview added (120 tests passing). Stage object IDs, not worktree bytes; local-only bounded cat-file, literal pathspec. This is inspection, not staged AI input or index application. Remaining: immutable blob-backed candidate input/consent/provenance and reviewed target semantics, base commit selection, conflicts/partial clone fixtures, safe full filter/LFS handling.
- Next slice: single-index-file remote candidate generation now uses separate frozen-blob consent and candidate type, no index/worktree application. Tests 125 passed. Working-tree bytes never substituted, provider saved identity revalidated. Remaining: staged local models/batching, explicit staged application semantics, baseline commits and full acceptance.
