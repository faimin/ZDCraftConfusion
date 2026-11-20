# Refactor checkpoint core validation

This is a core persistence and coordinator integration slice, not a completed user-facing resume workflow.

- Schema 1, UUID filenames, bounded 48 MiB JSON reads, at most 20,000 selected files, 1 MiB per source/candidate and 32 MiB total candidates. Generated code is private local plaintext; no credentials, original source bodies or authorization are persisted.
- Records bind exact root URL/device/inode, selected paths/hashes/sizes and provider/model/template provenance. Resume checks actual source bytes, not merely a historical scan. Restored candidates remain unverified and carry no application approval.
- Atomic writes in a private directory; corrupt/future records are not overwritten by candidate updates. Duplicate completion refused. No cross-process writer coordination or malicious-local-user TOCTOU guarantee.
- Coordinator's optional awaited callback runs after candidate validation and before the next request. Callback failure stops the queue, rather than becoming a per-file failure. Default workflows do not opt into disk persistence yet.
- Tests first observed missing interfaces, then green. `rtk proxy swift test`: **140 Core + 4 App = 144 passed**. `rtk proxy bash scripts/build-app.sh` succeeded. No external provider calls or user project writes; fixtures use isolated temporary directories.
- Remaining: explicit UI persistence choice, history/deletion, fresh transmission consent for remaining files, overall resume budget, local/staged workflow integration and GUI acceptance.
