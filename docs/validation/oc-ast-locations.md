# Objective-C AST file attribution (in progress)

Internal compiler-position prerequisite, not yet used by a cross-file rewrite API.

Missing ObjectiveCASTLocations RED compilation observed. Implemented bounded traversal of Clang ordered `inner` arrays; node loc then range begin/end update the last explicit emitted file. Does not enumerate dictionary values or treat includedFrom as owner. Targets require same-file nonnegative monotonic ranges; unknown files and macro spelling/expansion/presumed locations refuse. Bounded to 64 files, 100,000 visited nodes, depth 256 and 10,000 collected method/message nodes; caller must still validate offsets against source bytes and compiler symbol identity.

Focused command pending: synthetic elision/header versus includer ownership and unknown/macro/cross-file refusal, plus actual installed-Clang header/implementation/message fixture asserting source slice contents. No pass/full regression/package claim yet. JSON schema/version variance and unsupported location-bearing node properties remain constraints; do not claim general Clang SourceManager equivalence. Sources are synthetic isolated fixtures; no real project compilation occurred.

Focused `rtk proxy swift test --filter ObjectiveCASTLocationsTests` returned successfully: all 3 tests passed, including actual installed Clang file attribution (0.138s). Full regression and release package running. Existing unrelated WorkbenchSessionTests.swift:52 unused-expression warning remains. No cross-file selector rewrite or native integration yet.

Full `rtk proxy swift test` returned successfully: Core 291 / 69 suites + App 37 / 10 suites = 328 tests, including all 3 location tests and existing context/manifest suites. Release package remains pending. Author self-review only; no independent-review claim.

Release package returned successfully: production build/ad-hoc signature verification/Info.plist checks passed for location helper revision. A separately added cross-file rewrite test now expects the not-yet-implemented generateContext API; its RED command is pending and is not covered by those checks.
