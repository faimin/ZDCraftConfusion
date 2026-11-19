# Git incremental validation

- Core NUL-delimited porcelain v1 parser added. Tests preserve spaces/newlines/tabs/Unicode, reversed rename destination/source fields, untracked/deleted/conflicted status. Reject malformed/truncated/invalid UTF-8 output, unsafe paths and record/data size overflow.
- Documentation checked against Git porcelain v1: -z disables quoting, paths are repository-root relative, rename destination precedes original, submodule status normalized to M.
- Parser RED: missing type; full suite GREEN **78 Core + 4 App = 82 tests**. This is parser-only, not a real Git runner or completed incremental workflow.
- Pending: read-only bounded process runner, real isolated Git fixture tests, root-relative scope handling, working-tree UI and separate staged/base blob semantics.

## Read-only runner and working-tree UI (2026-11-20)
- Real temporary Git fixtures cover nested project paths, staged rename, unstaged edit/deletion, untracked files and preserved index bytes. Bounded nonblocking stdout (16 MiB), 15s per-command deadline, cancellation, owned process termination, no shell, no network commands. Synthetic noisy/stalled executables cover output overflow, timeout and cancellation.
- Incremental UI shows status including blocked deleted/conflicted entries, intersects current scan with eligible changed paths, reuses source-consent/candidate/parse/manual apply workflow. Refresh discards prior child scope. Current working-tree bytes only, not staged blobs or arbitrary baseline commits.
- Independent review identified repository clean/process filters can execute during status. Reader now fails closed when configuration (including includes) contains any `filter.*` entry, with clear UI reason. Sentinel fixture confirms refusal and no execution. This blocks filter-enabled repositories, including Git LFS; safe support remains pending. This preflight is not protection against a malicious local concurrent config replacement.
- No automatic fetch, hooks or fsmonitor; optional index locks/refresh disabled. Submodules deliberately ignored for source scope; complete submodule parity remains pending.
- Full final test suite and packaging recorded locally; real UI interaction, binary classification, staged/base content extraction and filter-enabled repository support remain unverified or unfinished.
- `rtk proxy swift test`: **83 Core + 4 App = 87 passed**. `rtk proxy bash scripts/build-app.sh` succeeded; diff whitespace check clean.
- Follow-up 2026-11-20: full-suite sampling reproduced a Foundation `waitUntilExit` cancellation hang. Cleanup now installs a termination handler and requests kill without blocking the executor. Latest suite: 94 tests passed. Review notes an existing `isRunning`/raw `kill` PID-reuse race remains; cancellation does not synchronously join termination. Dedicated process-control ownership and eventual-exit verification are pending; do not claim absolute process-ownership safety.
