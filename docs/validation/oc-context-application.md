# Objective-C closed-context application (in progress)

Dedicated ObjectiveCContextApplication preserves the generic .m-only CandidateApplication policy. Missing-type RED observed in both context and queued symbol commands; the queued symbol run did not execute strengthened symbol assertions.

Prepare freezes all original context bytes/root identity, checks candidate path/hash/import binding, privately compiles the exact overlay and previews retained changes without writing source. Confirm consumes one retained approval, rechecks all context files including unchanged inputs, compiles again and applies retained candidates via root-bound ChangeStore. No caller-provided syntax statuses, replacement root or edited confirm-time candidates. Discard invalidates suspended operations by revision; compiler invocations and store awaits retain an in-flight guard. Pre-cancellation cannot publish an approval.

Tests pending: explicit preview/no writes, header+implementation apply/exact restore, one-shot/discard refusal, unchanged caller mutation blocking all writes, invalid header overlay invalidating old approval, pre-cancellation, and identical-byte root substitution. Native integration and deterministic in-flight revocation tests remain open. No new full/package evidence yet.

Joint focused run passed 7 tests, then expanded run passed all 11 tests in 3 suites (context application 3, symbol tool 5, AST locations 3; 1.765s). Expanded run includes identical-byte root substitution and strengthened symbol byte/mapping assertions. Full regression and Release package running for unchanged production revision. Existing unrelated WorkbenchSessionTests.swift:52 unused JobStatus warning remains. Author self-review only so far.

Combined full `rtk proxy swift test` passed: Core 296 / 70 suites + App 37 / 10 suites = 333 tests. Includes all strengthened symbol assertions and all three context application tests. Release package pending; no production edits after this run began. Native integration and deterministic in-flight revocation remain unverified.

Combined `rtk proxy bash scripts/build-app.sh` completed successfully: Release build, local ad-hoc signature verification and Info.plist checks passed. Same production revision as the 333-test run. Author self-review only; native integration and deterministic in-flight revocation remain open. No notarization, publication, push or merge.

Follow-up revocation work: added continuation-driven validation suspension for both prepare and confirm. Initial RED was missing initializer dependency. Ruling: inject an internal context-validation operation rather than a test-only beforeValidation hook; public initializer still always uses the real closed compiler validator. Test adapter suspends then calls that real validator, proving no late approval/write after discard without sleeps or polling. This checks the validation-await boundary, not revocation after ChangeStore has begun a transaction. Focused run pending; no pass claim yet.

Focused `rtk proxy swift test --filter ObjectiveCContextApplicationTests` passed all 4 tests (1.303s), including suspended prepare/confirm discard with real compiler validation after barrier release. Full regression and Release package running. No mutation-test proof or independent review claimed; native integration remains open.

Revocation revision full regression passed 334 tests (297 Core + 37 App). This run did not include the later native context test. Release package remains pending. No independent review or native acceptance claim.

Revocation revision Release build/ad-hoc signature/Info.plist checks passed. Native integration changes made afterward are covered separately in oc-native-context.md; do not attribute this package evidence to the later view/model.

Residual boundary: no filesystem-wide lock of unchanged context files. External edits after final context recheck can race the transaction; changed destinations still use ChangeStore's existing hash/root checks and recovery journal. Compiler success is not proof of general behavioral equivalence.
