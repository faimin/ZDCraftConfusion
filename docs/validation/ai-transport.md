# AI transport validation

## 2026-11-19

- `rtk proxy swift test`: 51 tests / 11 suites passed.
- Provider configuration: versioned JSON round-trip; malformed/future data is not overwritten; duplicate IDs and unsafe endpoints rejected. Remote HTTP forbidden, loopback HTTP allowed.
- Security.framework Keychain implementation compiled; queries restricted to fixed application service and provider UUID, data-protection Keychain and no synchronization. Query/status tests only: **no live credential round-trip performed**.
- Request/response fixtures cover OpenAI-compatible, LM Studio, Anthropic Messages, Gemini `streamGenerateContent`, and Ollama native chat.
- HTTP backend tests use isolated URLProtocol fixtures: model discovery, byte-fragmented SSE/Unicode, NDJSON, HTTP failure, truncated stream, size limit, pre-cancelled consumer.
- Real ephemeral-port loopback HTTP fixture additionally verifies Unicode streaming, refused redirects (302 returned, not followed), and consumer cancellation after initial text, before terminal output. Python 3 is required for these two integration tests; only test-owned processes are terminated.
- No real cloud generation, existing local model generation, two-origin credential redirect leak, or Keychain prompt behavior verified. No user source was transmitted.
- Fresh-context review: malformed recognized payload types, OpenAI refusal chunks, and unverified discovery capability were reproduced by failing tests and corrected. Discovered models use `canGenerate: false` until separately verified.
- Protocol wire completion is required; EOF alone is failure. Slow consumers fail rather than silently drop output. HTTP redirects are refused and URLSession credential/cookie/cache stores disabled.

## Remaining scope

Native configuration UI, connection status, pagination/capability filtering, scheduler/retry, full/incremental refactor and Diff remain pending. Cloud credentials and model runtimes are not fabricated; no automatic cloud fallback or model download. Pre-cancelled request-count and two-origin credential redirect tests remain review-noted test gaps.

## Settings integration

- Native AI panel added: service editing, SecureField credential replacement, explicit model discovery, explicit fixed synthetic generation probe, cancellation and safe error messages. No automatic connection and no project source included.
- Manager regression tests cover credential retention on ordinary edits, clearing on endpoint changes, and preventing config save after credential failure.
- `rtk proxy swift test`: 54 tests / 12 suites passed; `rtk proxy bash scripts/build-app.sh` succeeded.
- UI compilation/package verified, not yet manually exercised. Keychain live behavior and real provider generation remain unverified.
- Independent review found endpoint credential rebinding under failed persistence and save/connection cancellation interleaving. Endpoint/protocol changes now stage under a new UUID; old credentials remain isolated (orphan cleanup deferred). Saving cannot be cancelled/unlocked by connection cancellation. Added publication-failure and independent-identity regressions. 56 tests pass. UI interleaving fix is inspected/build-verified, not directly UI-tested.
