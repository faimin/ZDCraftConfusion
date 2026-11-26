# Objective-C closed-context application (in progress)

Dedicated ObjectiveCContextApplication preserves the generic .m-only CandidateApplication policy. Missing-type RED observed in both context and queued symbol commands; the queued symbol run did not execute strengthened symbol assertions.

Prepare freezes all original context bytes/root identity, checks candidate path/hash/import binding, privately compiles the exact overlay and previews retained changes without writing source. Confirm consumes one retained approval, rechecks all context files including unchanged inputs, compiles again and applies retained candidates via root-bound ChangeStore. No caller-provided syntax statuses, replacement root or edited confirm-time candidates. Discard invalidates suspended operations by revision; compiler invocations and store awaits retain an in-flight guard. Pre-cancellation cannot publish an approval.

Tests pending: explicit preview/no writes, header+implementation apply/exact restore, one-shot/discard refusal, unchanged caller mutation blocking all writes, invalid header overlay invalidating old approval, pre-cancellation, and identical-byte root substitution. Native integration and deterministic in-flight revocation tests remain open. No new full/package evidence yet.

Joint focused run passed 7 tests, then expanded run passed all 11 tests in 3 suites (context application 3, symbol tool 5, AST locations 3; 1.765s). Expanded run includes identical-byte root substitution and strengthened symbol byte/mapping assertions. Full regression and Release package running for unchanged production revision. Existing unrelated WorkbenchSessionTests.swift:52 unused JobStatus warning remains. Author self-review only so far.

Combined full `rtk proxy swift test` passed: Core 296 / 70 suites + App 37 / 10 suites = 333 tests. Includes all strengthened symbol assertions and all three context application tests. Release package pending; no production edits after this run began. Native integration and deterministic in-flight revocation remain unverified.

Combined `rtk proxy bash scripts/build-app.sh` completed successfully: Release build, local ad-hoc signature verification and Info.plist checks passed. Same production revision as the 333-test run. Author self-review only; native integration and deterministic in-flight revocation remain open. No notarization, publication, push or merge.

Residual boundary: no filesystem-wide lock of unchanged context files. External edits after final context recheck can race the transaction; changed destinations still use ChangeStore's existing hash/root checks and recovery journal. Compiler success is not proof of general behavioral equivalence.
