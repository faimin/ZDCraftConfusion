# Allowlisted workbench event logs

- Workbench scan/recovery log now stores fixed typed event codes, timestamps and UUIDs rather than arbitrary interpolated strings. Project names/paths, transaction IDs, credentials, error descriptions and source/candidate text cannot be passed through this API. This is data minimization by construction, not a promise that regex redaction can sanitize arbitrary data.
- Retains newest 200 entries in memory; filter by info/error and fixed-code/localized-message query, maximum query UTF-8 size 512 bytes. No automatic log persistence/upload.
- Export prepares a schema-1 JSON snapshot of filtered events, presents exact bytes for review, then uses explicit system file exporter. Future log/filter changes do not alter the prepared Data snapshot. Export contains timestamps and random event identities; review before sharing. User-selected save path may overwrite after system confirmation.
- Scope is workbench scan and restore events only; other modules' diagnostics and on-screen errorMessage are not included. No full job diagnostic export or centralized all-module logging is claimed. GUI filtering/export/save dialogs not manually verified.
- Two Core tests cover filtering/schema/buffer/query limits/clear; App test proves filtered immutable snapshot excludes synthetic project path and secret-bearing on-screen error.
- `rtk proxy swift test`: **196 Core + 16 App = 212 passed**. `rtk proxy bash scripts/build-app.sh`: release packaged, local ad-hoc signature only.
