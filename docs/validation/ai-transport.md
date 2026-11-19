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
