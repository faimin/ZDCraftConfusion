# Flutter candidate overlay checks

Approved scope: completion roadmap item 7 and project validation of reviewed candidates. Continue existing Core API; no native execution or real Flutter invocation authorized by this plan.

Decision: validate immutable candidate overlays against snapshot path/original hash, copy effective bytes to independent per-check private roots, and return original/effective per-path SHA-256 plus manifest identity. Unselected checks report `notRequested`, not unavailable. Refuse duplicate/out-of-scope/wrong-hash/non-Dart or oversized candidates before any executable invocation. Preserve existing original-source freshness, collision and copy budgets.

- [x] RED: synthetic executable must see candidate bytes, source stays original, result binds hashes and unselected test status, duplicates refuse. Missing API compile failure observed before production changes.
- [x] Implement default-empty candidate parameter, validated overlay and result evidence without application authorization.
- [x] Focused/full tests and review, package then record actual evidence. Full Core 260 + App 35 = 295 passed; subsequent strengthened 6-test Flutter suite passed; independent review no findings; release production/ad-hoc signature/Info.plist checks passed.

Limitations remain: no real Flutter/dependency-cache resolution, no sandbox/offline guarantee, direct child only, no UI wiring. Hash evidence describes inputs, not semantic correctness or authorization to apply.

Independent read-only review: no findings. Additional rejection matrix covers wrong hash, missing/manifest/traversal paths, invalid UTF-8/NUL/blank/oversized bytes; runtime sentinel must remain absent. Candidate fixture also mutates analyze copy and expects test to receive the approved candidate again. Expanded tests are defense-in-depth, not separately observed RED regressions.
