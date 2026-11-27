# Pod approval lifetime (in progress)

Before enabling durable Pod path moves, verify cancellation/revocation across asynchronous analysis. Existing logical/module rename only; directory/podspec path moves remain unsupported.

Investigation: `confirm` removes the reviewed pending approval and calls `prepare` again. That call suspends for scanner/preview. `discard(id:)` only clears a matching published pending approval, not the already consumed confirmation. Hypothesis: discard during confirmation preflight can still lead to writes. New continuation-controlled fixture executes the real bounded ChangeStore preview and suspends its returned result, discards original approval, releases the result and requires confirmation refusal, exact original bytes, no transaction and fresh approval usability. No sleeps or timing-based assertions.

Missing-preview-dependency RED queued. No reproduced behavioral defect or fix claimed yet. Earlier native-lifetime full/package commands predate this test; if a queued build includes the new test, attribute missing-interface failure correctly, not to native production regression. No project Ruby, CocoaPods command, network/dependency acquisition or source upload is involved.

RED observed twice: missing internal preview initializer first, then after adding only the real-preview adapter the test reproduced successful confirmation after discard, changed Podfile/spec bytes and a pending transaction (5 issues, 0.015s). Added revision invalidation for suspended preflight and retained revision/approval checks after confirmation's rescan returns. Public initializer always executes real bounded preview. Post-preview cancellation is also checked before publishing. Focused Pod suite running. No guarantee of cancellation once ChangeStore transaction execution begins; path moves remain unsupported.

Focused 4-test Pod suite passed (0.022s); expanded fixture additionally covers discard during a replacement preparation. Expanded suite passed all 4 tests / 2 lifetime parameter cases (0.024s), with exact original bytes, no pending transaction and fresh approval apply/restore. Full regression and Release package running at unchanged production revision. Native lifetime follow-up separately committed as 2119a7e with its prior 336-test/Release evidence. No whole-Pod completion or independent review claim.

Full regression passed 337 tests (298 Core / 70 suites + 39 App / 10 suites), including both Pod lifetime parameter cases. Release package remains pending. No production edits after these validation commands began.

Release verification passed at the same production revision: production build, local ad-hoc signature and Info.plist checks. Final evidence: reproduced behavioral RED followed by 4-test expanded focused GREEN and full 337-test GREEN plus Release checks. Author self-review only. Recovery-backed path moves and real CocoaPods/dependency-bearing acceptance remain open; no post-transaction-start cancellation guarantee.
