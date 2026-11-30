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

### Task 3c: Ordered Clang JSON ownership
Internal `ObjectiveCASTLocations.collect(tree:inputPath:allowedFiles:) throws -> [LocatedNode]`; consume only ordered `inner` children, maintaining the last explicitly emitted source file in Clang serialization order. Process each node's loc then range begin/end in emission order; includedFrom is not ownership. Reject macro spelling/expansion/presumed locations and any explicit nonmanifest file on spelled ranges; malformed target ranges fail closed. Carry correct current file into method/message nodes and return bounded start/end offsets with dictionary for subsequent selector/owner resolution. Reject target ranges crossing file boundaries. Skip implicit/forward-reference summary nodes without ranges. This helper only attributes compiler positions; lexical accounting and byte-range validation against the frozen original still belong to the rewrite stage.
Tests: synthetic Clang shape with A.h explicit interface location then elided method, A.m explicit implementation then elided method/message; includedFrom(A.m) must not redirect header edits. Unknown/macro/cross-file range refused. Compiler fixture later must compare actual multi-TU declaration/message changes and untouched bytes, not merely fabricated JSON.

Task 3c progress: missing-type RED observed, bounded ordered traversal implemented. All 3 focused tests passed, including installed Clang AST with header method/implementation/message source slices. Full regression/package running. No transform integration yet; not an independent SourceManager replacement.

Task 3c full result: Core 291 + App 37 = 328 passed; package pending.

### Task 3d: Closed-context selector rewriting
Add explicit `ObjectiveCSymbolTool.generateContext(snapshot:prefix:mappingJSON:)`, preserving existing single-file API. Return existing result type with schema-2 mapping whose scope digest binds sorted relative paths and original digests; refuse schema-1 imported mapping. Use private manifest tree and ordered AST file attribution for each .m; collect only closed supported class methods/messages, protect existing dynamic/protocol/category/property/family surfaces. Same selector must have exactly one mangled owner throughout scope. Require every selector component token occurrence outside comments/import lines to be accounted by AST edits; refuse ambiguous/unresolved references. Headers and shared declarations deduplicate same edits; global replacement uniqueness unchanged. Validate complete overlay with private context validator and recheck originals before returning candidates. Syntax validations in result are scoped compiler evidence; public application remains explicit batch review, no implicit writes.
Required regression: header + implementation + second-TU message, stable mapping reuse, all three candidates, compiled context, root-bound batch application/restore exact bytes. Negative test: schema-1 mapping, forged scope/mapping, unrelated same-selector owners, missing selected context/import, runtime selector, changed input. No framework/protocol/general project claims. Existing single-TU restrictions remain unchanged.

Task 3d Ruling: generic CandidateApplication rejects .h and must remain fail-closed — initial end-to-end candidate generation reached invalidConfiguration at this gate. Test now asserts refusal and verifies synthetic restore with internal root-bound ChangeStore transaction only. Cost: public/native header application remains unavailable until context-specific approval/revalidation is implemented. Do not interpret scoped compiler status as standalone header application consent.

### Task 3e: Dedicated context application approval
Keep generic CandidateApplication unchanged. Add a dedicated ObjectiveCContextApplication actor accepting snapshot plus candidates, not caller-supplied syntax statuses. Prepare freezes the entire manifest, compiles the exact overlay privately, previews the exact candidate set and stores one private approval bound to all inputs/root identity. Confirm consumes that approval once, rechecks every context source including unchanged inputs, privately recompiles the retained overlay, rechecks the frozen manifest and applies only the retained changes through root-bound ChangeStore. A new prepare or discard invalidates old approvals; stale asynchronous completion may not publish authorization after discard. Confirmation cannot accept edited candidates or a substitute root. No additional dependency acquisition or scripts. Residual concurrent external writes after final context check must be disclosed; do not claim filesystem-wide atomic locking of unchanged inputs.
Tests first: prepare writes nothing, exact multi-file preview/confirm/restore, repeated/discarded confirmation refuses, changed unchanged caller/header blocks all writes, invalid overlay refuses before approval, replaced root refuses and cancellation cannot create an approval. Native entry point follows only after this gate has evidence.

Task 3d/3e progress: generateContext revision full 330/package passed. Gate missing-type RED observed, then implementation passed initial 7-test joint suite and expanded 11-test suite (3 gate + 5 symbol + 3 AST); exact source bytes, forged mappings, unchanged caller mutation, invalid overlay, pre-cancellation and root substitution covered. Combined full/package running. Generic header gate unchanged. Deterministic in-flight revoke and native integration still open; no whole-module completion claim.

Task 3d/3e combined full result: Core 296 + App 37 = 333 tests passed. Package pending. All strengthened tests included; author self-review only. No production edits since run began.

Task 3c–3e combined package result: Release build/ad-hoc signature/Info.plist checks passed for the same production revision as 333 tests. Commit the bounded Core implementation and evidence; next work remains deterministic in-flight revocation and native context review integration, not a whole-module completion claim.

Task 3e revocation follow-up: continuation barrier test written first; missing initializer RED observed. Ruling: use internal validation dependency injection rather than test-only lifecycle hook — permits deterministic suspension at a real async boundary while public initializer remains compiler-backed; injected test adapter still executes real compiler after resumption. Cost: internal initializer is privileged and must never be exposed as caller-supplied public validation. Test covers discard during prepare and confirm, no stale approval/write and no transaction, not cancellation after transaction start.

Revocation focused result: all 4 context application tests passed (1.303s). Full regression/Release package pending. Production dependency remains internal and public compiler validation mandatory.

### Task 3f: Native closed-context selector review
Reuse SwiftSymbolPanelModel's Objective-C mode with an explicit closed-context toggle rather than silently changing single-file semantics. Preserve legacy schema-1 single-.m workflow when off; when on use generateContext schema-2 and ObjectiveCContextApplication. Native model owns a separate context approval and retained generation snapshot, never routes headers through RefactorPanelModel's generic batch application. Review exact retained candidates with existing batch Diff sheet and risk acknowledgement; context confirmation uses only approval ID. Reset/configuration edits cancel preparation, invalidate revision and discard pending context approval; late completion must discard its returned approval. Security-scoped access lasts through generate/prepare/confirm. Do not claim actual native acceptance from model tests.
Tests first: context generation publishes header/implementation/caller without writes, generic approval stays nil, context review previews exact files, acknowledgement required, confirm creates recoverable transaction, reset invalidates approval, stale original context blocks apply. UI labels distinguish Swift standalone profile from OC closed .h/.m profile and explain no frameworks/modules/scripts/general project rename. Minimum-window/VoiceOver checks remain manual acceptance until exercised.

Task 3f test started: closed-context model test expects explicit mode, separate approval, no generic header approval, risk acknowledgement, recoverable apply/restore and reset refusal. Missing-interface RED pending; queued SwiftPM build may include this test in earlier full regression, so do not misreport a new missing-interface build failure as a production regression. No native UI evidence yet.

Task 3e revocation evidence finalized: full 334 tests and Release/ad-hoc signature/Info.plist passed before native implementation. Task 3f missing-interface RED observed; model implemented and both model tests passed (1.183s). Added explicit UI mode, independent sheet routing and context-specific risk disclosure without changing generic gate. Full regression running; later presentation-only Swift-help visibility edit requires latest-source build/focused verification. Native visual/accessibility/bookmark acceptance and model in-flight reset characterization remain open.

Task 3f full result: 335 tests passed (297 Core + 38 App). Final view-only help visibility change awaits latest-source focused model/gate run and Release package. No new production changes after these latest commands began. Actual GUI/accessibility/bookmark evidence and model in-flight reset characterization remain open.

Task 3f latest-source focused result: 4 Core gate + 2 App model tests passed, latest view compiled. Release package still pending; no native interactive acceptance claim.

Task 3f latest-source Release build/ad-hoc signature/Info.plist passed. Commit bounded native integration plus Core revocation dependency/test. Full 335 + final 6 focused/package evidence; author self-review only. Actual native acceptance and model reset-during-preparation remain open.

Task 3f model lifetime follow-up: test now suspends after the real context gate has prepared an approval but before the model receives it, resets the model, sets a new status and releases the late result. Requires no approval/candidates resurrection, preserved new status, idle state, discarded Core approval and no writes/transaction. Internal preparation dependency must pair with the same real context gate; normal initializer remains compiler-backed. Missing-interface RED running. No timing sleeps/polling or fabricated compiler passes.

Model lifetime result: missing-initializer RED observed; internal preparation dependency added, paired with real gate. All 3 model tests passed (0.961s). This characterizes existing revision protection, not a reproduced behavioral defect. Full regression/Release package pending. Native interactive acceptance still open.

Model lifetime verification finalized: full 336 tests (297 Core + 39 App) and Release/ad-hoc signature/Info.plist passed, before Pod production dependency edits. Commit native model lifetime separately; author self-review, no interactive acceptance claim.

### Task 4a: Pod approval lifetime before durable moves
Investigation: Pod confirm consumes `pending`, then calls asynchronous public `prepare` to rescan/preview. `discard(id:)` only checks `pending`, so the consumed approval ID cannot revoke suspended confirmation. Before adding file/directory move semantics, prove and fix this lifecycle boundary. Test suspends real ChangeStore preview during confirmation, discards original ID, releases preview and requires no writes/transaction plus fresh approval usability. Internal preview dependency must execute real bounded preview; public initializer retains mandatory real preview. First missing-interface RED queued behind previous validation. Ruling: approval revocation is a prerequisite to moves — a durable move journal cannot compensate for an explicitly revoked operation being applied; cost is postponing move implementation until the gate is sound. No move support or bug reproduction claimed yet.

Task 4a RED→GREEN: missing preview initializer RED, then real-preview fixture reproduced discarded confirm writing two files and creating a transaction (5 issues). Revision checks now invalidate suspended preview publication and confirmation handoff, with mandatory public bounded preview and cancellation check. Pod suite 4 tests passed (0.022s); expanded two-case prepare/confirm revocation suite passed (0.024s). Full regression/Release package pending; no post-transaction-start cancellation or move support claim. Native lifetime follow-up committed separately as 2119a7e.

Task 4a full regression passed 337 tests (298 Core + 39 App), including both lifetime parameter cases. Release package pending. Author diff self-review checked internal-only preview injection, post-await revision/cancellation guards, exact preview comparison and unchanged root-bound transaction application. No independent review or durable-move completion claim.

Task 4a Release build/ad-hoc signature/Info.plist checks passed with unchanged production sources. Commit approval-revocation prerequisite and tests. Durable Pod path moves and dependency-bearing/native acceptance remain open.

### Task 4b: Recoverable bounded local Pod directory move
Missing PodPathMoveTool RED observed. Ruling: use a separate versioned directory-move journal rather than adding ambiguous move records to legacy replacement journals. First profile: one ASCII top-level local Pod directory to absent ASCII top-level destination, exact static single-declaration Podfile path rewrite, retain podspec filename/module name. Freeze bounded complete directory tree (including empty directories), root/directory identity and original Podfile; reject symlinks/special files/hard links, collisions, internal storage, traversal and mutable source. Approval previews exact Podfile bytes plus source/destination. Write private durable intent before no-replace directory rename; subsequent Podfile update is non-atomic as a batch. Recovery detects original/moved directory location by identity and complete frozen content, validates both Podfile states before writes, refuses external changes/occupied original, and permits reopen/idempotent restore. No Ruby/CocoaPods/build scripts, native UI or complete logical+path rename claim. General nested directories, podspec filename moves and shared recovery UI integration deferred until this primitive has evidence.

Task 4b progress: bounded independent move journal implemented after missing-type RED. Valid child path tests initially failed; Foundation probe localized `/private/var` enumerated URL canonicalization; rebuild children from validated parent/basename. Normal/reopen/idempotent/interrupted/external edit/occupied target/source/symlink/stale inventory/future schema tests passed. Storage privacy fixture reproduced 0755 RED, fixed to enforce 0700 before writes; expanded 8 Pod tests passed (0.030s). Full regression and Release package pending. No shared recovery/native integration or general reference correctness claim; no power-loss/fsync guarantee or externally deleted content reconstruction from digest-only directory inventory.

Task 4b full regression: 341 passed (302 Core + 39 App). Latest Release package pending. Primitive remains bounded and not native-integrated; author self-review only.

Task 4b Release build/ad-hoc signature/Info.plist checks passed at unchanged production revision. Commit bounded primitive and exact evidence; native/shared recovery integration and broader journal/reference acceptance remain open. No whole-module completion claim.

### Task 4c: Native Pod directory-move review
RED test names explicit `useDirectoryMove`, separate move approval, acknowledgement gate, apply/restore and reset invalidation. The production model uses a separate move journal path from legacy ChangeStore; test must inject the same move storage and restore through the move tool boundary, not mix transaction stores. UI exposes a distinct toggle and sheet with bounded path/mutation/non-atomic disclosures. Native visual/accessibility and shared recovery-list integration remain out of scope for this slice.

Task 4c focused GREEN: native model test passed (0.027s), including independent approval, acknowledgement gate, same-journal recovery discovery/restore and reset invalidation. Full regression passed 342 tests (302 Core + 40 App). Latest Release package pending; no GUI/accessibility or shared recovery-list completion claim.

Task 4c final evidence: latest focused 8 Core + 1 App tests passed; latest Release build/ad-hoc signature/Info.plist passed. Commit native bounded move review/recovery integration separately from Core primitive. GUI/accessibility/shared recovery-list and broad Pod semantics remain open.

### Task 4d: Recovery discovery fault isolation (2026-11-30)

Follow-up to `e6f2ffb` (panel review, 346 tests/Release build) and `8c5d09d` (workbench discovery, 347 tests/Release build). Those two revisions were built with `swift build -c release`, not newly packaged/signed or interactively accepted. Workbench integration is bounded; it does not complete native recovery acceptance, security-scoped root handling, approval lifetime/concurrency, journal hardening or general Pod semantics.

Reproduced a concrete discovery regression: an isolated valid ChangeStore transaction plus one corrupt UUID-named Pod move journal produced an empty ordinary recovery list. New behavior test failed at `model.transactions == [id]`. Separate error handling now clears only the failed store's list and leaves the healthy store visible. The test also restores the healthy transaction and verifies exact original bytes. Focused WorkbenchHistoryModelTests: 7 passed. Full regression and packaged-app verification pending. No changes to log formats, no network/model/dependency operations, and no writes to real projects.

Task 4d full regression: `rtk proxy swift test` passed 348 tests (302 Core in 441.271s + 46 App in 22.012s), including the discovery regression and exact-byte restore. Packaged-app verification remains pending; no production changes since this full run began.

Task 4d package result: `rtk proxy bash scripts/build-app.sh` passed Release compilation (34.97s), local ad-hoc signing and Info.plist verification for the same production sources. No GUI/accessibility/security-scope acceptance or notarization claim. Recovery discovery fault isolation is ready as a focused fix; broader first-five-module scope remains open.

### Task 5a: Explicit AI protected identifiers (2026-11-30)
Files: new `Sources/ConfutionCore/Transformation/RefactorProtection.swift`, RefactorCoordinator/RefactorFailureKind, the three AI consent gates, RefactorPanelModel/View; tests `RefactorProtectionTests.swift` plus native model test.
Interface: `RefactorProtection(symbols:) throws` and `RefactorProtection.parse(_:)` (comma/whitespace separated). At most 256 unique case-sensitive ASCII identifiers `[A-Za-z_][A-Za-z0-9_]*`, 1...128 bytes; no selectors/regex/owners. `.none` keeps exact legacy prompt and `refactor-v1` provenance. Coordinator gains default `.none` `protection:` parameter: per file, only listed names that occur as complete identifier tokens in that file's original text are appended to that file's prompt, so no name from another file is transmitted. After extraction each such name must occur at least as many times as in the original; any loss refuses the candidate with new per-file `.protectedSymbolChanged` (queue continues). Token boundary is any Unicode letter/digit/underscore/`$`, so `fooBar`/`foo2`/`fooé` are not `foo`. Lexical count over whole text including comments/strings: a guard against renames/removals, not semantic proof — a model moving a name into a comment while renaming code is not detected and must be disclosed.
Consent binding: gates store protection in consent; non-empty protection changes templateVersion to `<base>+protect-<sha256 of sorted names>`, so checkpoints created with one list cannot resume under another and provenance shows the guard. Weighted and local gates forward identically. Native: one text field shown in the review sheet; editing it invalidates pending approval.
Tests first: parse/validation limits and duplicates; per-file prompt contains only names present in that file and legacy prompt is byte-identical with `.none`; candidate dropping/renaming one occurrence refuses while the next file proceeds; added occurrences accepted; token boundaries; templateVersion/checkpoint resume refusal on changed list; native field invalidates approval and is forwarded.
Out of scope: automatic dynamic-surface detection (@objc/selectors/public), structure/token chunking, staged/historical gate protection.

Task 5a result: both missing-interface REDs observed (Core type, native field). 7 Core protection tests + local GGUF forwarding test + 1 native model test passed. Full regression 357 passed (310 Core + 47 App); Release build/ad-hoc signature/Info.plist passed at the same production revision. Author self-review only; lexical guard, not semantic proof. See `docs/validation/ai-protected-identifiers.md`.
