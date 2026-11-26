# Git raw-source consent attribute binding

Approved scope: completion roadmap Git filter/LFS policy and functional design source review. Continue inline, no new network or repository-filter execution.

Decision: expose index/fixed-commit conversion attributes in the exact one-shot source consent, then re-read and compare them before transmission. Explicitly reviewed raw UTF-8 blobs remain usable even with a configured filter; do not execute drivers, resolve LFS, or imply worktree equivalence. Existing pointer refusal remains mandatory. This avoids both silent transformation and an unnecessary blanket ban on reviewing raw Git text.

- [x] RED: real isolated Git fixture binds filter/eol metadata, rejects changed metadata before backend invocation and verifies nonexecution sentinel.
- [x] Add equatable attributes to consent; production readers query matching index/fixed-commit attributes; internal read fixtures default to unspecified metadata.
- [x] Present raw-source conversion disclosure in native transmission confirmation.
- [x] Focused/full regressions, independent review, release package and actual evidence before commit.

Evidence: initial test compilation RED on missing consent attributes; focused 7 passed; full Core 254 + App 35 = 289 passed; independent review no important findings; production package/ad-hoc signing/Info.plist passed. See `docs/validation/git-consent-attributes.md`.

Limits: reads of blob and attributes are sequential, not a hostile concurrent Git writer transaction. No conversion or LFS resolution is introduced.
