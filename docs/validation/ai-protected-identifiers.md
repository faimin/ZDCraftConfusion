# AI protected identifiers (2026-11-30)

Explicit, user-listed identifiers that AI refactoring candidates must not rename or remove. Applies to the cloud, local GGUF and weighted multi-provider worktree gates. Staged/historical gates are unchanged.

## Behavior
- `RefactorProtection`: at most 256 unique, case-sensitive ASCII identifiers `[A-Za-z_][A-Za-z0-9_]*`, 1–128 bytes each. No selectors with colons, regex or owner qualification; list each selector component separately. Native field accepts comma/whitespace separation.
- Per file, only listed names that occur as complete identifier tokens in that file's original text are appended to that file's system prompt. Names from other files are never transmitted. Empty protection keeps the legacy prompt byte-for-byte.
- After extraction, every such name must occur at least as many times as in the original. Any loss refuses that file's candidate with `.protectedSymbolChanged`; the queue continues. Added occurrences are allowed.
- Token boundary: any Unicode letter/digit, `_` or `$`, so `fooBar`, `foo2`, `fooé`, `$foo` are not `foo`.
- Non-empty protection changes provenance templateVersion to `<base>+protect-<sha256 of sorted names>`. Checkpoints created under one list cannot be resumed under another (verified refusal), and candidates show the guard in provenance.
- Native: editing the field revokes pending cloud, local and weighted approvals. Invalid text refuses preparation with a fixed status. Every review sheet lists the exact protected names.

## Limits (disclosed)
Lexical occurrence count over the whole text, comments and strings included. It is a guard against renames and removals, not semantic proof. A model that renames the code use but adds the name to a comment is not detected. No automatic detection of dynamic surfaces (`@objc`, selectors, `public`) yet. No structure/token chunking.

## Evidence
- RED: missing `RefactorProtection` compile failure, then missing native `protectedSymbolsText` compile failure.
- Focused: 7 `RefactorProtectionTests` (validation/parsing bounds, token boundaries, templateVersion binding, per-file prompt disclosure, refusal with continued queue, legacy prompt, cloud checkpoint resume binding, weighted forwarding) plus local GGUF fake-runtime forwarding/provenance test. 1 native model test (forwarding to cloud and weighted gates, edit invalidation, invalid-input refusal).
- Full regression: `rtk proxy swift test` passed 357 tests (310 Core in 436.150s + 47 App in 22.315s).
- Release: `rtk proxy bash scripts/build-app.sh` passed Release build (36.22s), local ad-hoc signing and Info.plist check at the same production revision.
- Author self-review only. No real provider/model requests, no GUI or accessibility acceptance.
