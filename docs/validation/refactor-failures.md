# Typed candidate queue failures

## Additive retry jitter
- Production retry wait now adds a uniform 0–50% of the base backoff (first 0–0.5s, second 0–1s) to max(base, valid server delay), capped at 60s. A server delay above 60s is still terminal, not shortened. No jitter is consulted for partial output, permanent errors, or exhausted attempts.
- Internal deterministic random/sleep dependencies support repeatable boundary testing; invalid injected random samples stop before another request. Production randomness uses Swift's standard random source. This is per-request spread, not provider-wide rate limiting/cooldown.
- Three tests cover lower/mid/upper jitter bounds, Retry-After minimum and cap, invalid random values, and preservation of original partial-stream failure. Existing cancellation/backoff and three-attempt suites remain green.
- Final `rtk proxy swift test`: **158 Core + 6 App = 164 passed**. Release package succeeded; no real requests, credentials or project modifications. Consent copy updated to describe variable waits.

## Bounded Retry-After
- HTTP 429/502/503/504 may carry numeric wait metadata parsed from bounded Retry-After header (nonnegative integer seconds or strict IMF-fixdate). Never retain raw headers/error bodies. Unknown/invalid header uses prior fixed backoff.
- Decorator waits max(base 1s/2s, server delay), with at most 60s per wait; longer valid server requests are not shortened, but stop retry. Nonfinite/negative direct metadata also stops. Existing three-attempt, same-backend, no-event retry boundary and cancellable sleep remain.
- Tests cover HTTP propagation via isolated URLProtocol, parser dates/past/invalid/overflow, header wait/overlong/partial/allowlist and invalid numeric metadata. Final **155 Core + 6 App = 161 tests passed**; release package succeeded. No real service request; jitter/provider-wide rate cooldown remains unimplemented.

- `RefactorFailureKind` classifies source preflight, provider/transport/protocol/output, aggregate budget and local runtime failures. UI uses fixed safe messages; no error descriptions, response bodies, prompts or credentials are retained.
- HTTP 401/403 and missing credentials stop the queue after the failing file; invalid configuration also stops. Later items are marked `notAttempted`, not sent. Rate limits/server/network errors remain per-file failures after the backend's existing retry policy; no extra retries or fallback added.
- Snapshot hash mismatch, unsafe/unreadable paths, invalid UTF-8/NUL and input limit have distinct pre-transmission errors. Output requires terminal completion. Aggregate budget failures stop later sends; oversize individual output does not silently become an aggregate failure.
- Persistence callback remains outside per-file error recovery and propagates its original error, stopping the queue. Cancellation remains cancellation, not a failure record.
- Tests observed missing typed interface RED, then green. Authentication test verifies one backend call for two paths; unknown error with secret domain/body is redacted; rate/timeout tests verify per-file queue behavior. Source mismatch and aggregate budget assertions extended.
- `rtk proxy swift test`: **152 Core + 6 App = 158 passed**. Release package built; isolated synthetic backends only, no real service calls. Full scheduler/rate configuration and Retry-After/jitter remain open.
