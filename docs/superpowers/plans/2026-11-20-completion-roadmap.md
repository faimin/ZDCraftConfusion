# Full capability completion tracker

User request: implement every remaining capability and direct installed-model usage. This tracker preserves the complete scope; it does not assert a delivery date or full implementation. Continue in this feature branch with tests and focused commits. No repeated phase approval required; external side effects still require authorization.

Binding scope: `../specs/2026-11-19-confution-functional-design.md` and `../specs/2026-11-19-confution-parity-matrix.md`.

## Execution order and exit criteria
1. **Installed models and process lifecycle** — explicit GGUF/MLX selection, metadata validation, owned-process cleanup without PID reuse, offline inference, backend/source-consent integration, real synthetic-prompt run. Inventory alone is not completion. See `2026-11-20-installed-models.md`.
2. **Git completeness** — index blobs, explicit commit baseline, precise immutable scope, safe filter/LFS handling, binary/submodule reports, nested/special-path fixture tests. Never substitute worktree bytes for index contents.
3. **AI production pipeline** — weighted scheduling, configurable concurrency/rates, Retry-After/jitter, typed failure reporting, structure/token-aware chunks and protected symbols, versioned per-file checkpoints/resume, build/type/behavior checks, explicit batch approval and version switch. Resume must obtain fresh transmission consent.
4. **Swift symbol tooling** — syntax/index-backed class/method mappings, scope/collision checks, dynamic interfaces protected, mapping import/export/reuse, cross-file and interface-file updates; build and restore fixture hashes.
5. **Objective-C tooling** — Clang-backed selector and multi-argument rewriting, protocol/delegate/accessor linkage, framework/Pod exclusions, interface-file updates; compile/behavior/restore fixtures.
6. **Pod rename** — local/remote distinction, static podspec/Podfile/reference/PCH/binding scan, conflict-free mapping, moves/journal, refuse ambiguous Ruby; local fixture build/restore, no remote writes.
7. **Flutter** — pubspec/Dart scope/config, Dart validation and available Flutter checks, reviewed application and restore; isolated fixture tests before/after.
8. **Injection** — configurable ratio/complexity/location/filter, syntax-backed insertion, repeat/seed controls, preview and transactional apply; prove fixture behavior preservation, no unsupported detection-evasion claims.
9. **Steganography** — carrier/capacity scan, versioned compression/authenticated-encryption/shard container, embedding/extraction and resource transactions, companion loader Pod; corrupt/wrong-key/capacity/round-trip/version tests for each supported carrier.
10. **Project/workbench completeness** — configurable scanning/exclusions, versioned settings import/export, bookmarked project/model paths, resumable job UI, redacted/filterable/exportable logs, shortcuts/accessibility/help.
11. **Final acceptance** — real providers and local runtimes separately from mocks, Keychain prompts, GUI screenshots/flows, synthetic multi-language projects build/behavior/restore, all modules present, packaging and documented signing/notarization status. Missing credentials/models must be listed as unverified, not success.

## Progress as of this request
- Foundation, consent/candidates, Swift parse-only/manual single-file apply, working-tree Git and bounded retry are committed. Last prior commit `320e975`.
- Installed-file inventory and selection UI are being added; runtime integration remains next. All other exit criteria above remain open unless separately evidenced.
- No automatic downloads, paid requests, pushes/merges, real-project experimental writes or original-program sample writes are authorized by this tracker.

## Execution ledger — continued implementation
- Git historical source slice: local-only commit resolution and bounded regular-file blob reads; fixed commit identity carried through independent source consent and candidate provenance. Historical candidate UI never applies to index/worktree. `swift test`: 126 Core + 4 App = 130 passed; release packaging succeeded. Baseline diff is NOT completed by historical inspection alone.
- Ruling: reuse the existing non-applicable staged candidate gate with an explicit optional commit ID rather than route historical data through working-tree snapshots — preserves source identity and prevents writes; naming remains staged for source compatibility, while UI explicitly labels the selected source.
- Current remaining scope is still §7–18 above, including real model/GUI acceptance and language-specific tooling. Do not infer overall completion from the test count.
- Git baseline tree-diff slice: bounded raw NUL diff between two fixed commit IDs, nested-project relative paths, mode/object identities, explicit deleted/symlink/submodule reports. No rename similarity, textconv/external diff, fetch or checkout. Native UI pins target and baseline before path inspection; target candidates use fixed commit. `swift test`: 128 Core + 4 App = 132 passed; signed release package built. Binary classification remains at individual blob inspection, not batch report; full text hunks/filter/LFS support still open.
- Git textual inspection slice: pure byte-preserving full-file unified preview (common prefix/suffix retained; middle deletion/insertion, not minimal-edit), NUL/non-UTF8 classification, final-newline markers, 1 MiB each input/4 MiB output cap. Commit Diff reads both pinned objects, includes deletion preview; UI has separate Diff actions and no write path. Final tests 131 Core + 4 App = 135 passed; package succeeded. Batch binary report, LFS/filter support remain open. One earlier run failed `cancellationReapsStartedChild` parsing fixture PID; subsequent full runs passed, not diagnosed as fixed.
