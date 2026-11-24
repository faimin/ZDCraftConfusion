# Fixed-commit conversion attribute metadata

`GitCommitReader.attributes` reads `filter`, `working-tree-encoding` and `eol` with `git check-attr --source=<validated fixed commit ID> -z`. No checkout, conversion/filter driver, textconv, network or worktree/index mutation. Global/system attribute configuration is disabled; repository-local `info/attributes` may still override the tree and is disclosed in the native historical preview. Older Git versions without `--source` fail closed rather than substitute index/worktree attributes.

The bounded 32 KiB NUL-triplet parser validates the exact requested path, three known distinct attribute names and nonempty UTF-8 values. Native historical blob preview reads metadata against the same fixed commit ID and shows it alongside the blob identity. These are conversion metadata, not proof of equivalence to converted working-tree bytes.

Test `fixedCommitAttributesDoNotUseNewIndexRules` first failed for the missing API, then passed: commit rule `historic` remains distinct from staged rule `current`; a configured historical clean driver is not executed. Existing index attribute tests also passed. Final full regression pending. Complete configured-filter/LFS policy and broader fixtures remain outstanding.

Full regression `version-final-suite.log` subsequently completed with Core 245 + App 25 = 270 passing tests. This establishes automated regression for this implementation, not native GUI acceptance or complete filter policy parity.

Final combined regression passed Core 245 + App 27 = 272 tests; release package build, local ad-hoc signing and Info.plist checks also passed. Native historical-preview GUI acceptance remains pending.
