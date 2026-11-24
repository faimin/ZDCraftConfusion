# Consent-bound weighted provider routing

Continue inline under approved completion roadmap, no external requests. Implement deterministic smooth weighted round-robin assignment of sorted selected paths across validated unique provider configurations (1–16 providers, weights 1–100). Prefer explicit precomputed per-destination assignments over runtime fallback: consent can display exact endpoint/model/path sets and a failure never sends a file to another destination. No random routing or source duplication.

## Tasks
1. RED→GREEN pure planner tests: weighted counts/order stability, unique assignment, bounded weights/providers/paths and duplicate identities, invalid configuration refusal.
2. RED→GREEN one-shot multi-provider consent gate: immutable internal assignments, exact backend identity set, no backend use until confirmation, reprepare/discard invalidates approval, source freshness, per-provider provenance, shared total candidate budget. Sequential coordinator invocation retains current admission/cooldown behavior. No checkpoint support until multi-destination provenance persistence is separately implemented.
3. Native explicit routing input/review integration; never replace existing single-provider consent or enable silently. Tests for route preparation/reset; full suite, release and validation ledger.

Ruling: deterministic exact per-file preassignment instead of dynamic weighted fallback — prevents unreviewed destinations/source disclosure; costs adaptive load balancing and retry failover. Broader chunking/protected-symbol/project validation and staged checkpoints remain separate roadmap work.
