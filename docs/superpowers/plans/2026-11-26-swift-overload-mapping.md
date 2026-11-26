# Swift overload mapping execution ledger

Binding scope: approved functional design §6–7 and completion roadmap Swift symbol tooling. Continuous inline execution; no new external effects.

## Decision
Use existing compiler USRs to distinguish overloaded methods and equal base names in separate scopes rather than rejecting every duplicate base name. Retain whole-scope lexical accounting, original/candidate compiler checks, unique replacement names, imported mapping scope/hash checks and protocol/dynamic refusal. No imported framework/project support is implied. Global textual replacement is not an alternative because it cannot distinguish overload call resolution.

## Task
- [x] RED: cross-file synthetic fixture with two overloads and an equal name on another type; assert three distinct USRs/replacements and mapping reuse, compile/run before/after stdout 42, exact restore.
- [x] GREEN: remove only the global method base-name uniqueness restriction; retain class-name/USR uniqueness and fail-closed unaccounted references.
- [x] Verify existing symbol tests, full suite, release packaging and independent review before recording completion.

Ruling: keep existing feature branch and approved execution order rather than create a separate worktree — user requested continuation and the branch is clean at task start (`501b3e0`) — shared module scope remains deliberately restricted.

Verification: focused symbol suite 4 passed; final full suite Core 253 + App 35 = 288 passed. Independent static review no actionable findings. Release production/ad-hoc signing/Info.plist verification passed. Duplicate replacement and unrelated same-spelling variable protections passed in full suite.
