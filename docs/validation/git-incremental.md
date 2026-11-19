# Git incremental validation

- Core NUL-delimited porcelain v1 parser added. Tests preserve spaces/newlines/tabs/Unicode, reversed rename destination/source fields, untracked/deleted/conflicted status. Reject malformed/truncated/invalid UTF-8 output, unsafe paths and record/data size overflow.
- Documentation checked against Git porcelain v1: -z disables quoting, paths are repository-root relative, rename destination precedes original, submodule status normalized to M.
- Parser RED: missing type; full suite GREEN **78 Core + 4 App = 82 tests**. This is parser-only, not a real Git runner or completed incremental workflow.
- Pending: read-only bounded process runner, real isolated Git fixture tests, root-relative scope handling, working-tree UI and separate staged/base blob semantics.
