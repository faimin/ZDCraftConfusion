# Bounded job-history storage

Root cause confirmed: unbounded `Data(contentsOf:)` decoded valid oversized records and followed record symlinks; history had no candidate-count limit. Dedicated fixtures reproduced all three acceptance gaps before implementation.

JobStore now uses shared bounded no-follow/nonblocking regular-file reads (1 MiB), checks encoded size before writing, creates private directories and sets written files to 0600. Existing corrupt/future records remain protected. History enumerates direct entries, checks cancellation, refuses >1000 UUID JSON candidates and retains fixed per-ID diagnostics rather than arbitrary localized error text. Schema and persisted status are unchanged; interrupted running records are not silently resumed or rewritten.

`rtk proxy swift test --filter JobStoreTests`: 7 passed, including oversized/symlink load/save and >1000-history refusal RED→GREEN. Full `rtk proxy swift test`: 235 Core +22 App =257 passed. This does not establish descriptor-relative parent-directory race safety, cross-process storage locking, bounded aggregate decoded history bytes or resumable full-workbench jobs. Existing app-support directories are not recursively chmod'ed; newly created directories are private, written record permissions are explicitly set.
