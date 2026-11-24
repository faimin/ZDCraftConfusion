# Read-only Git index attribute policy

Continue approved Git completeness roadmap inline. Query `git check-attr --cached -z filter working-tree-encoding eol -- <literal path>` under existing sanitized/no-fetch command environment. Parse exact path/attribute/value triplets, no shell, no filter execution. Index attributes intentionally differ from worktree attributes and do not claim historical commit attribute identity.

1. RED→GREEN indexed attribute tests: staged/worktree disagreement, nested cwd, named filter reporting/no sentinel execution, unspecified/unset interpretation.
2. Expose read-only metadata in staged inspection with clear raw-object/no-conversion semantics. Keep historic metadata explicitly separate until source-tree attribute support/toolchain validation exists.
3. Full suite/build and validation ledger. No filter execution, LFS download, checkout or index modification by product.

Ruling: report conversion requirements rather than execute repository-defined commands — maintains no-execution boundary; costs automatic conversion/filter parity.
