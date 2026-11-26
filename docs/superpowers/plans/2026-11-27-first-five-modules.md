# First five modules implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use executing-plans inline. Preserve the approved continuous-execution workflow; do not request renewed phase approval.

**Goal:** Complete the outstanding Swift, Objective-C, Pod, AI and injection scope, without confusing restricted fixtures with general project acceptance.

**Architecture:** Extend compiler-identity-backed transformations rather than textual name substitution. Share immutable reviewed context and root-bound recovery; never infer remote transmission or project-script execution permission from a scan.

**Tech Stack:** Swift 6, macOS 15+, Swift Testing, installed Swift/Clang tools. No MLX or implicit dependency acquisition.

**Spec:** `../specs/2026-11-19-confution-functional-design.md`, `../specs/2026-11-19-confution-parity-matrix.md`, approved `2026-11-20-completion-roadmap.md`.

## Global constraints
- Keep user source unchanged until explicit candidate application.
- No downloads, paid/model requests, real-project experimental writes, push/merge or arbitrary project scripts.
- Synthetic acceptance, real toolchain acceptance and GUI acceptance remain separate.

## Review focus
- Same-spelled declarations in distinct scopes must retain distinct identities and references.
- Dynamic/interface references must be protected, never silently left stale.
- Interrupted Pod moves must restore without overwriting externally changed paths.
- AI routing/chunk retries must not transmit beyond the exact reviewed destination/scope.
- Injection exclusions must apply before generation and preserve deterministic selection.

## Task 1: Scope-aware Swift class mappings
Files: `Sources/ConfutionCore/Transformation/SwiftSymbolTool.swift`, `Tests/ConfutionCoreTests/SwiftSymbolToolTests.swift`.
Interface: existing `generate(snapshot:kind:prefix:mappingJSON:)`, same mapping schema and globally unique replacements; compiler USR, not base spelling, identifies a class.
- [x] Add same-name nested classes on distinct owners, constructor references, deterministic mapping reuse and exact restore regression. Strengthened fixture gives each class a distinct method so wrong-owner rewriting cannot silently typecheck.
- [x] Run filtered regression and observe existing unsupported-name refusal: RED `.unsupported`, 17.468s.
- [x] Remove only base-name uniqueness restriction if compiler identity resolves every reference; retain unresolved-token refusal and candidate typecheck.
- [x] Focused/full 310 tests, independent review no findings and release checks passed; committed cb5bdf1. Does not close the rest of Swift scope.

## Subsequent module work packages (not completion claims)
- Swift: project/import index and protected protocol/dynamic/interface context, including typed cross-file references. Pin each newly supported AST shape with failing compiler fixture before changing refusal policy.
- Objective-C: extend `ObjectiveCSymbolTool.swift` beyond one translation unit with explicit header/context manifests; test header/implementation/selector linkage and ambiguity before exposing native entry.
- Pod: extend `PodRenameTool.swift` and Changes journals with reviewed file/directory moves, versioned durable recovery and interruption/conflict fixtures before enabling moves.
- AI: extend coordinator/consent/checkpoints for token/structure budgets, protected symbols, dynamic assignment within reviewed destinations and staged/historical/multi-target resume; no fallback outside consent.
- Injection: extend compiler-backed body generators with exact symbol filtering, native configuration and dependency context; test exclusion, ratio, repeat, compile/run/restore.

Each work package needs its concrete interface/test plan after source investigation; this document does not pretend those implementation decisions or work are already complete. Finish with multi-language synthetic project build/behavior/restore, full suite, review and release packaging. External fixtures/credentials remain separately unverified.

## Task 2: Compiler-located injection symbol filter
Files: new `Sources/ConfutionCore/Transformation/InjectionSymbolFilter.swift`, SwiftBodyInjection.swift, ObjectiveCBodyInjection.swift and `Tests/ConfutionCoreTests/InjectionSymbolFilterTests.swift`.
Interface: add default-empty `includingSymbols: [String] = []`, `excludingSymbols: [String] = []` to both body generate overloads. Exact case-sensitive Swift base names / OC complete selectors; excludes win, empty includes allow all, no regex or owner ambiguity claims. At most 64 combined names, 256 UTF-8 bytes/name, ASCII identifiers separated by colons; reject malformed entries before compiler launch. All overloads/owners sharing a name receive the same filter decision. No matching supported bodies refuses, not an unchanged candidate.
- [x] RED missing API/helper compilation failure observed for compiler-backed selection/exclusion and malformed-name tests.
- [x] Implement shared bounded exact matcher, use compiler AST name alongside body offsets, pass options through snapshot overloads. No textual brace/name search.
- [x] Core 4 strengthened tests and full native 315 regression passed; compiler validation retained. Independent static reviews found no confirmed transformation/stale-publication defect. See validation ledger for exact revisions.
- [x] Native controls forward options, invalidate old review and reject append mode with filters; 5 model tests passed. Status wording regression reproduced RED and fixed; post-fix 5 model tests passed.
- [x] Final expanded full 319 tests (Core 282 + App 37), Core 7/native 6 focused suites and same-production-revision release/ad-hoc signature/Info.plist checks passed. Default-name/nested/multi-selector characterization included.
- [ ] Minimum-window GUI and deterministic in-flight invalidation remain unverified; do not represent model-test evidence as GUI acceptance. Commit only with final checks recorded.

Ruling: retain per-declaration filtering, not subtree exclusion — compiler traversal already treats nested functions independently; native help discloses it. Cost if misunderstood: an accepted nested function can change bytes inside an excluded outer function. Add explicit regression for both directions.

## Task 3 investigation: Closed Objective-C header context

Installed Clang probe (synthetic A.h + A.m, no project/dependency execution) confirmed JSON locations elide file names: the interface loc names A.h; nested method loc/range only carry offsets and includedFrom(A.m); implementation loc switches to A.m, then its methods/messages elide file again. `includedFrom` identifies the includer, not the file owning the edited bytes. A recursive dictionary walk cannot safely infer this attribution; do not extend the existing walker by treating includedFrom as owner or concatenating sources.

Implementation direction (not yet implemented): retain existing single-file API/schema behavior; add an explicit closed-context path for bounded .h/.m snapshots. Materialize only verified manifest bytes in a private tree; permit only literal quoted local imports resolved to manifest paths, refuse macros/conditional directives/frameworks/traversal/cycles and unlisted inputs. AST traversal must preserve Clang serialization order and file-context inheritance, or use an explicit-file location API; every edited range must resolve to exactly one manifest file. Aggregate stable path+digest scope binding, globally unique selector replacements, lexical accounting per original file, compiler validation for each affected translation unit, source/root rechecks before publication. Imported schema-1 single-file mappings must not authorize a multi-file scope.

Required RED fixtures before implementation: shared header declaration + implementation + second translation-unit message; exact mapping reuse, header candidate included, unchanged source before approval, root-bound batch apply/restore. Negative fixtures: external/angle/traversal import, preprocessor macro, duplicate/case-colliding paths, unresolved receiver/selector, same selector on unrelated owners, stale header, changed root, ambiguous location and partial imported mapping. Header candidate application cannot use the standalone no-preprocessor validator as scope evidence; preserve explicit whole-context verification separately.

### Task 3a: Manifest boundary (prerequisite, not cross-file rename completion)
Files: new internal `ObjectiveCSourceManifest.swift`, `ObjectiveCSourceManifestTests.swift`.
Interface: synchronous `init(snapshot:) throws`, immutable root identity/path-sorted original bytes/digests, per-file source with only approved import directives blanked preserving byte count/newlines, resolved import graph; `recheck() throws` validates root and every file before publication. No subprocess, source writes, macro expansion or external reads.
Limits: 1...64 .h/.m files, at least one .m, 1 MiB each, 8 MiB aggregate, normalized case-insensitive unique safe relative paths. Exactly one supported directive shape: `#import "Name.h"` at column zero, ASCII safe relative path resolved against importing file directory and present in manifest. No traversal, backslash, absolute path, angle import, macros, continuations, digraph/trigraph or comment-obscured directives; refuse rather than speculate. Header imports only; reject graph cycles and headers unreachable from a translation unit. Conservative rejection inside comments/strings is permitted for this initial profile.
Tests RED→GREEN: literal shared header from two .m files, import stripping preserves byte offsets/newlines, deterministic path order and no writes; stale bytes/root replacement; malformed/unknown/cyclic/unreachable/external imports, duplicates/count/byte limits. This helper is not a public/native cross-file feature until AST attribution, multi-TU compiler verification and mapping/application tests are implemented.

Progress: missing-type RED observed; internal manifest implemented and expanded 3-test suite passed (shared import graph/no writes/stale header, rejected import syntax/cycle/unreachable/duplicate/count, root replacement/size/skipped metadata). Full regression and release package running. Fourth aggregate-budget/symlink/case-collision fixture was added after full run started; subsequent focused command pending. No cross-file AST rewriting implemented yet.

Full result received: Core 285 + App 37 = 322 passed, including first 3 manifest fixtures. Fourth fixture/package pending. Author static pass checked short-circuit count bounds, bounded graph recursion, normalized path collisions, no external import resolution, offset-preserving blanking, all-file/root recheck. This is self-review, not independent review, and does not establish compiler-level isolation or universal C preprocessing semantics.

Task 3a verification: expanded 4-test suite and release package/ad-hoc signature/Info.plist passed. Prerequisite ready for subsequent compiler integration; full cross-file task remains open.

### Task 3b: Private multi-translation-unit verification
Internal `ObjectiveCContextValidator.validate(snapshot:candidates:) async throws -> SyntaxValidationStatus`: use closed manifest originals plus exact-path/hash-bound overlays; at least one candidate, no duplicate/unlisted paths, same 1 MiB/file and 8 MiB total bounds. Candidate import graph must be identical to frozen originals. Reject newly introduced directives/macros via the same manifest parser before any compiler run. Materialize verified originals/replacements with private file permissions and preserved relative paths, compile each .m separately using installed xcrun clang, no scripts/build config/plugins or user environment; no clang module/PCH loading. Recheck all manifest originals/root before returning status. This is evidence only, never application authorization.
Tests first: header+implementation+separate caller passes with matching header/implementation selector candidates; header-only mismatching method signature fails at compilation; changed import target and unlisted/wrong-hash/duplicate candidates refused; original files unchanged. Root/source staleness still checked by manifest. This stage does not perform symbol rewriting or expose native controls.

Task 3b progress: missing-type RED observed; private validator and hash/import-bound overlays implemented. Initial 2 tests passed, then strengthened explicit second-TU failure check passed (2 tests / 0.370s). Added conservative @import whitespace/newline rejection in manifest parser to close module import syntax separate from # directives; compiler also disables modules/default include search. Full regression/package running. Internal status evidence remains separate from application gates; no native integration or AST rewrite yet.

Task 3b full result: Core 288 + App 37 = 325 tests passed, including all 4 manifest fixtures and strengthened context checks. Package still pending. No production change since this run began.

Task 3b package result: production build/ad-hoc signature/Info.plist checks passed. Internal prerequisite verified with author self-review; AST rewrite and native integration remain open.
