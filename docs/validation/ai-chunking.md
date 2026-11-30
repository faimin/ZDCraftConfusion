# AI structure-bounded chunking (2026-11-30)

Opt-in splitting of oversized AI refactoring inputs for the cloud, local GGUF, weighted multi-provider and staged/historical Git gates. Task 5c (protected identifiers for staged/historical gates) is recorded at the end.

## Behavior
- `RefactorChunking(maxChunkBytes:)`: `nil` (`.none`) or 256...1,048,576 UTF-8 bytes. Native field: empty means no chunking, otherwise a decimal integer in range; invalid text refuses preparation with a fixed status and sends nothing.
- Files at or under the budget, and every file when chunking is off, send exactly the legacy single request (byte-identical prompt).
- Oversized Swift/Objective-C (.h/.m/.mm)/Dart files are split only at line ends outside comments (Swift/Dart nested), strings (Swift raw/multiline with interpolation, Objective-C `@"…"`/char literals, Dart raw/triple with `${…}` interpolation) and preprocessor conditionals (`#if`…`#endif`, Swift and Objective-C), where bracket depth is zero and the line is blank, closed a brace block, ends in `;`, or closes the outermost conditional. Parenthesized attributes such as multi-line `@available(...)` never create a boundary; Objective-C directive lines carry no brackets; no split immediately before `@end`.
- Segments are packed greedily into ordered chunks of at most the budget; their concatenation is exactly the original. Any single segment over the budget, unsupported file types and more than 4096 chunks refuse the file with `.chunkLimit` before any part of it is sent; the queue continues.
- Each part is sent in order with the legacy prompt plus `part i of n` wording. Protected identifiers (explicit and detected from the whole file) are named only in parts that contain them, and every part must keep its own occurrence counts; a loss refuses before later parts are sent. Whitespace-only parts are retained verbatim without a request. Missing trailing newline of a part output is restored. Any part failure keeps no partial candidate; the file yields one candidate or none. Output budget is cumulative per file.
- The caller's per-request context check runs before every later part and remains fatal (it is not converted to a per-file failure).
- Provenance templateVersion appends `+chunk-<bytes>-v1` after the protection suffix, so checkpoints cannot be resumed under another budget (verified refusal). Consents carry the budget; every review sheet and the staged/historical sheet show it. Editing the native field revokes pending cloud/local/weighted approvals.

## Limits (disclosed)
- Byte budget, not tokenizer-aware token counting. Each part is refactored without seeing the others, so cross-part consistency (renames, shared helpers) is not guaranteed; protection checks only catch losses of listed/detected names.
- Lexical boundary heuristic, not a parser. Swift regex literals, Objective-C macros that open braces outside directive lines, and other unusual syntax can produce wrong boundaries; the result is still a byte-exact original split, so a wrong boundary affects candidate quality, not unreviewed writes. Classes/types larger than the budget are not split internally (refused).
- No dynamic or token-aware load balancing across providers: the weighted gate still assigns whole files.

## Evidence
- RED: missing `RefactorChunking`/`chunking:` compile failure; native missing `chunkBudgetText` compile failure.
- Focused: 7 `RefactorChunkingTests` (budget validation/templateVersion; exact Swift segments with comments/nested comments/multiline/raw/interpolated strings and attribute attachment; OC conditional/`@end` and Dart raw/interpolated segments; unsupported type and oversize refusal; coordinator ordered parts, per-part protection disclosure, legacy small file; unsplittable refusal with zero requests and per-part loss refusal; cloud gate provenance/checkpoint resume binding; weighted and staged forwarding/assembly) and native panel test (forwarding to cloud/weighted gates, edit revocation, invalid budget refusal).
- Mutation check: disabling Dart raw-string handling or Swift interpolation handling makes the corresponding segment tests fail; restored afterwards.
- Full regression: `rtk proxy swift test` passed 373 tests (324 Core in 433.811s + 49 App in 21.791s), no intermittent failure this run. Release: `rtk proxy bash scripts/build-app.sh` passed Release build (37.68s), local ad-hoc signing and Info.plist check at the same production revision.
- Author self-review only. No real provider/model requests, no GUI or accessibility acceptance.

## Task 5c: staged/historical protected identifiers
`StagedCandidateGate.prepare(root:relativePath:provider:protection:chunking:)` binds protection to the staged/historical consent; the confirm path now uses the shared coordinator candidate helper, so names present in (or detected from) the frozen blob are appended to its prompt and any loss refuses with `.protectedSymbolChanged`. templateVersion is `refactor-v1-index`/`refactor-v1-commit` plus protection/chunk suffixes; the default stays the legacy prompt. Native staged/historical view gains the same field, toggle and budget with sheet disclosure; it remains preview-only with no apply path. RED: missing `protection:` compile failure. 2 `StagedProtectionTests` plus existing 7 staged gate tests passed. The staged view has no model and therefore no native model test; it is compile-checked only.
