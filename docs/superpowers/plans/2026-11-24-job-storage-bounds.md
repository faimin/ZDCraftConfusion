# Bounded job-history records

Root cause: JobStore.load uses Data(contentsOf:) without a size/type gate; history enumerates an unbounded directory and stores raw localized errors. Existing preferences/checkpoint stores use bounded no-follow regular-file reads. Bring job history to that boundary without changing stored schema or claiming resumability.

1. Reproduce valid oversized envelope and symlink load/save acceptance with isolated fixture tests.
2. Use bounded regular-file reads, encode-size refusal before write and private permissions. Protect existing corrupt/future records. History bounded to 1000 candidate records, safe fixed per-ID diagnostics rather than localized payload errors.
3. Focused and full tests, record actual evidence. No production history deletion or implicit resume/rewrite of running records.
