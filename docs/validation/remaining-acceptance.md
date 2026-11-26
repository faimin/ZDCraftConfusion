# Remaining acceptance register (2026-11-24)

This register prevents “all modules have an entry” from being confused with full completion. User asked for continuous execution; no intermediate approval is required except newly external/security-sensitive effects. MLX was explicitly excluded by the user and is no longer a blocker.

## Outstanding implementation / validation
- Swift symbols: framework/import/project indexing, protocol/dynamic/interface-file protection/update, overload/scope mapping and broader names; current compiler-backed standalone profile is restricted.
- Objective-C: cross-file/header/framework/Pod context, protocol/delegate/accessor/category/interface-file linkage; single-translation-unit selector profile only.
- Pod: directory/file moves and durable move recovery, broader static dependency configurations and PCH/bindings, actual CocoaPods build/behavior/restore; current logical/module name profile leaves paths unchanged.
- AI: explicit precomputed weighted multi-provider selection/consent is implemented and tested. Saved original/candidate switching now has a native review entry and one-shot root-bound reapplication; post-review-fix full regression passed (Core 245 + App 27 = 272), release package/ad-hoc signing/Info.plist checks passed. Native GUI/sandbox acceptance remains pending. Dynamic/token-aware load balancing, structural/token chunking and protected-symbol context, multi-target/staged/historical checkpoint resume and comprehensive project build/behavior checks remain. Shared provider admission/retry/checkpoints and reviewed batch replacement do not close these.
- Injection: restricted Swift explicit-return body profile passed typecheck and synthetic runtime fixture. Restricted self-contained OC method-body AST location/insertion now supports native review; synthetic runtime output and exact restore passed, full Core 250 + App 35 = 285 regression passed. Subsequently strengthened boundary coverage passed all 4 focused Core tests; release packaging/ad-hoc signing/Info.plist checks passed. Richer filters and general dependency-bearing project semantics remain; fixtures are not universal preservation guarantees. See `oc-body-injection.md`.
- Git: index and fixed-commit filter/encoding/eol metadata reporting is implemented without executing drivers; historical/index divergence and nonexecution tests and full 270-test regression passed. Native historical-preview GUI acceptance remains pending. Complete configured-filter/LFS policy and full fixture coverage remain; never silently resolve/download LFS or execute repository filters.
- Flutter: dependency-bearing Flutter build/test and process-tree lifecycle acceptance; standalone Dart checks only.
- Steganography: additional carrier scope and loader/real Pod/resource/GUIs. Existing PNG single/shards/encryption/resource restore remain supported, not hidden/detection-free claims.
- Workbench: bounded metadata-only job history query/filter/detail and coordinated recovery/version refresh are implemented; latest regression passed (Core 247 + App 32 = 279), independent review found no important defects, and release package/ad-hoc signing/Info.plist checks passed. Full resumable job orchestration, all-module redacted logs/settings/accessibility/shortcut audit and GUI walkthrough remain.
- Checkpoint browser: UUID-ordered 20-record pages now show project basename/model/progress/bytes; selection clears old authorization/candidates and only inspects. Full Core 247 + App 34 = 281 passed, expanded selection/pagination tests separately passed; release packaging and independent review passed. Async overlap/selection-versus-suspended-preparation handshake tests and native GUI remain unverified. This does not close staged/historical/multi-target resume or full job orchestration.

## External acceptance requirements (not silently authorized)
- Real GGUF inference: explicit existing model/runtime selection; no whole-home/cache scan or model downloads. Fake CLI tests remain mocks.
- Real providers: explicitly configured endpoints and credentials, fixed synthetic prompt or separately confirmed source scope. No paid/source request under test-suite authority.
- Keychain: actual prompt workflows require interactive acceptance evidence.
- GUI: screenshots and native navigation/importer/review/recovery flow, including sandbox bookmark behavior. Build/model tests are not GUI evidence.
- Signing: release locally ad-hoc signed, not Developer ID notarized. No publishing credentials or notarization authorization present.

Latest verified test counts belong in the per-feature ledger, never infer completion from count. Background test/build results must be received before marking them passed.
