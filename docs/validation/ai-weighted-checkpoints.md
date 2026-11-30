# AI weighted multi-destination checkpoints (2026-11-30)

Closes the weighted gate's checkpoint gap ("多服务分配暂不支持检查点"). Checkpoint storage format is unchanged.

## Behavior
- `WeightedRefactorConsentGate(checkpointStore:)`; `prepare(..., saveCheckpoint:)` requires a store. On confirm, one checkpoint per destination is created before the first request, each bound to that provider's provenance (provider ID, model, protection/chunk templateVersion) and that destination's exact paths. Candidates are recorded to their destination's checkpoint as they are produced; the result returns every checkpoint ID.
- `prepareResume(ids:snapshot:providers:protection:chunking:)`: 1–16 unique IDs; the supplied providers must map one-to-one onto the checkpoints' recorded provider IDs (no missing, extra or duplicate destination). Each checkpoint is resumed with its own provenance, so a changed project snapshot, model, protection list, detection mode or chunk budget refuses. Recorded paths must be disjoint across checkpoints. Remaining files stay assigned to their recorded destination; weights are ignored and nothing is rebalanced.
- Confirmation rechecks every resumed checkpoint (remaining paths and restored count) before sending. A destination whose files are all complete needs no backend; any backend outside the reviewed destinations refuses.
- Native: the weighted panel accepts "save checkpoint" and comma/whitespace-separated checkpoint UUIDs for resume (the button no longer disables in either case); the status lists all per-destination checkpoint IDs; the review sheet discloses creation or resume. Invalid or mismatched resume input refuses with a fixed status and sends nothing.

## Limits
- Static precomputed assignment only: no dynamic or token-aware load balancing, no failover to another destination. Checkpoints hold generated source in local plaintext, as for single-destination checkpoints. Staged/historical gates still have no checkpoints.

## Evidence
- RED: missing `saveCheckpoint:`/`prepareResume(ids:...)`/`checkpointIDs` compile failure (Core); native test failed on `saveCheckpoint == true` and missing resume consent before implementation.
- Focused: `WeightedCheckpointTests` (per-destination summaries/provenance/paths; refusal without store, with missing provider, duplicated IDs, changed protection; resume restores successful candidates, keeps owners, sends only failed files, final union equals all paths with original provider provenance) and `WeightedCheckpointPanelTests` (native save flag, multi-UUID resume consent, invalid input refusal), with existing protection/chunking/panel suites.
- Full regression: `rtk proxy swift test` passed 381 tests (331 Core in 434.306s + 50 App in 22.080s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (39.55s), local ad-hoc signing and Info.plist check at the same production revision. Author self-review only; no real provider requests or GUI acceptance.
