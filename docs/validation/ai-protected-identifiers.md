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
Lexical occurrence count over the whole text, comments and strings included. It is a guard against renames and removals, not semantic proof. A model that renames the code use but adds the name to a comment is not detected. Automatic detection is opt-in and heuristic (see Task 5b below). No structure/token chunking.

## Evidence
- RED: missing `RefactorProtection` compile failure, then missing native `protectedSymbolsText` compile failure.
- Focused: 7 `RefactorProtectionTests` (validation/parsing bounds, token boundaries, templateVersion binding, per-file prompt disclosure, refusal with continued queue, legacy prompt, cloud checkpoint resume binding, weighted forwarding) plus local GGUF fake-runtime forwarding/provenance test. 1 native model test (forwarding to cloud and weighted gates, edit invalidation, invalid-input refusal).
- Full regression: `rtk proxy swift test` passed 357 tests (310 Core in 436.150s + 47 App in 22.315s).
- Release: `rtk proxy bash scripts/build-app.sh` passed Release build (36.22s), local ad-hoc signing and Info.plist check at the same production revision.
- Author self-review only. No real provider/model requests, no GUI or accessibility acceptance.

## Opt-in dynamic-surface detection (Task 5b)
- `detectsDynamicSurfaces` adds, per Swift/Objective-C file, names lexically detected from that file's own original bytes to the explicit names present. Same prompt suffix and occurrence-loss refusal; nothing from another file is sent. Provenance appends `+surfaces-v1`, so checkpoints cannot cross detection modes. Native toggle revokes pending approvals; sheets disclose the mode.
- Swift: comments (nested) and strings (raw/multiline; interpolations ignored) stripped. Declarations after `@objc`/`@objc(name)`/IB attributes/`@NSManaged`/`@GKInspectable`/`@objcMembers` and `dynamic`/`public`/`open`/`override` (only when followed by a declaration keyword, so `handle.open()` is not a marker); `@objc(...)` names; direct members of `@objcMembers` types and `@objc` extensions/protocols; `public`/`open` enum cases and protocol requirements; `#selector`/`#keyPath`; string contents of `Selector`/`NSSelectorFromString`/`NSClassFromString`/`NSProtocolFromString`.
- Objective-C (.h/.m/.mm): type/category/`@protocol(...)`/`@class` names, property names with `getter=`/`setter=`, `@synthesize`/`@dynamic`, every selector component of line-start `-`/`+` method declarations, `@selector`, and the string lookups above.
- Not detected: Dart, KVC/KVO string keys, unmarked optional protocol conformances (for example delegate methods), names inside interpolations/macros, storyboard/XIB references, computed runtime strings. Over-approximation can add refusals; omissions weaken the guard. This is a heuristic, not dynamic-reference analysis.

### Evidence (5b)
- Detection tests were written together with the implementation, so a separate RED run was not observed. Substitute check: forcing the detector to return nothing made both language fixture tests fail; restored afterwards. Native toggle: missing-member compile RED observed, then GREEN.
- Focused: 5 `DynamicSurfaceDetectionTests` (Swift and OC expected/excluded names, unsupported languages, templateVersion mode, coordinator refusal of a detected-only name with prompt disclosure) and 2 native panel tests.
- First full run: 315 Core with 1 failure in unrelated `OwnedProcessGroupTests.timeoutAndOutputLimitStopGroupDescendantWrites` (descendant marker file appeared under full-suite load); 48 App passed. That opt-in runner has no production caller and its record already discloses that group signals are not atomic against concurrent forks. The test passed 5/5 in isolation. Not diagnosed or fixed in this slice.
- Second full run: 363 passed (315 Core in 434.384s + 48 App in 21.657s). Release build (37.77s)/ad-hoc signature/Info.plist passed at the same production revision. Author self-review only.
