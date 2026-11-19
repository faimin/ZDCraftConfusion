# Bounded generation retry

## Implemented scope
- Source-approved candidate generation uses the same immutable backend/request for at most three attempts. Delays are 1s then 2s; discovery and synthetic provider probes remain single-attempt.
- Eligible failures: HTTP 429/502/503/504 and URL errors cannotFindHost/dnsLookupFailed/cannotConnectToHost before any generation event. Authentication, malformed protocol, EOF, output validation, partial text, ambiguous timeout/connection loss, and cancellation do not restart generation.
- Confirmation sheet discloses repeated transmission and possible charges. No automatic fallback or project writes.
- Stream is bounded to 256 events and terminates on backpressure rather than dropping text silently. Consumer termination cancels the producer; backoff is cancellable.

## Limitations
- Fixed policy only: no Retry-After header handling, jitter, weights, configurable rate limits, persistent attempt history or resume checkpoints yet. Rejected requests may still have costs; this is not exactly-once delivery.
- No real provider request was made for validation. Automated results are recorded after execution below.

## Validation (2026-11-20)
- RED: tests failed to compile because the retry decorator did not exist. GREEN: `rtk proxy swift test` passed **90 Core + 4 App = 94 tests**; `rtk proxy bash scripts/build-app.sh` succeeded.
- Seven retry tests cover preserved request/backoff, exhaustion, permanent/ambiguous errors, partial text, EOF, pre-cancelled generation and cancellation during backoff. The latter uses a bounded handshake and cancellation acknowledgement, not an immediate consumer-only assertion.
- Independent review found no retry production blocker; cancellation-test handshake strengthened as requested. Deferred coverage: explicit buffer overflow, every allowlisted code, empty-text and post-finished events, discovery forwarding. These are not claimed tested.
- Full-suite first run exposed an existing Git cancellation hang in `Process.waitUntilExit`, confirmed by process sampling. Removed synchronous run-loop waiting from cleanup; termination handler/Foundation retain responsibility for child reaping. Existing noisy/timeout/active-cancellation regression passes in the green full suite. Cleanup sends SIGKILL but does not synchronously join child termination.
- Focused cleanup review accepts removal of synchronous waiting, but identifies a pre-existing raw PID check-then-signal race: `isRunning` followed by `kill` cannot guarantee the PID has not been reaped/reused. This is not resolved here; coordinated process-control ownership and eventual-child-exit tests remain required. Cancellation currently requests termination, not a synchronous teardown guarantee.
