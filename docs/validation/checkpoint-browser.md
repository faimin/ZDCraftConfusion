# Checkpoint metadata browser

Adds App-only presentation rows: UUID, project basename, model ID, completed/total counts and saved candidate byte count. No root URL, selected paths or candidate source stored in list rows. This is metadata browsing, not proof that a record is resumable. Existing explicit summary details may show original paths only after selection/inspection.

Reads at most 20 summaries sequentially per UUID-ordered page, out of the existing 1,000 identifier boundary. Each summary still uses existing bounded schema validation (up to 48 MiB serialized record); browsing decodes candidate data transiently and is not a metadata-index implementation. Corrupt/unreadable record counts are visible and valid peers remain listed. No disk schema migration, download, network or model execution.

Selecting a visible row resets prior candidates/authorization, sets its UUID and explicitly inspects it. It does not select provider/runtime/source scope, send source, apply, resume or delete. Resume still requires the original source hashes/root identity/model provenance and fresh source consent. Deletion remains exact-revision confirmed.

Missing-list and missing-select API tests observed RED then GREEN. Isolated App fixture covers metadata/progress, path-free presentation, corrupt peer, visible-ID selection and no authorization/candidates; single focused test passed. Added 21-record disjoint-page/invalid-page test to full suite currently running. Release rebuild and independent review pending. No manual GUI/VoiceOver/real model acceptance claimed; MLX excluded.

Independent review completed with no important actionable defects. It recommended stronger populated-state selection and async overlap/reset regressions; these are coverage recommendations, not verified defects. Added actual existing source consent, candidate and syntax evidence before row selection, asserting all are cleared; this expanded fixture is running separately and is not included in the earlier full-run snapshot. Suspended-preparation behavior remains covered by the existing reset test; direct selection-versus-suspended-preparation and refresh overlap handshake coverage remain deferred. No native constrained-window reachability evidence yet.

Full regression `checkpoint-browser-full.log` completed successfully: Core 247 + App 34 = 281 tests. It includes the initial browser and 21-record pagination cases, but predates the populated-authorization test expansion, whose focused result is pending. Release rebuild result also remains pending.

The subsequent expanded focused run passed both tests: populated source consent/candidate/syntax evidence is cleared by selecting a listed checkpoint, and the 21-record pagination/invalid-page checks still pass. No production code changed after the 281-test full run; only test assertions were strengthened. Release rebuild result remains pending.

Release rebuild subsequently passed: `rtk proxy bash scripts/build-app.sh` production compilation, local ad-hoc signing and Info.plist validation succeeded for `dist/Confution.app`. Not notarized. Native GUI/VoiceOver/real model acceptance remains unverified.
