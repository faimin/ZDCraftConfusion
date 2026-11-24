# Recovery storage link boundary

Inspection of storage hardening found journal/backup reads still follow symlinks through Data(contentsOf:). Reproduce matching-byte external journal/backup acceptance with isolated fixture; this is independent of project root identity enforcement.

Use existing component validator relative to storage root and bounded no-follow regular-file reads for journals/backups. Journal limit 4 MiB, backup limit existing carrier maximum (32 MiB); no automatic deletion or migration. Keep root identity and digest preflight. This is path preflight, not hostile-process descriptor-relative race protection; document limits and test then run full suite.

Ruling: new storage read bounds must be mirrored in apply before source writes, not accepted as manual-recovery-only for newly created transactions. Add oversized-original regression first, then bound both original/replacement bytes and journal encoding before journal publication. Existing oversized records remain untouched and explicitly unsupported for automatic recovery.
