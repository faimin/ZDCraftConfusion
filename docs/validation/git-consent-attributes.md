# Git conversion metadata in source consent

## Implemented
- One-shot staged/fixed-commit source consent now carries exact filter, working-tree-encoding and eol attributes from the matching source reader.
- Confirmation re-reads attributes alongside raw blob identity/bytes. Metadata changes invalidate the consumed approval before backend invocation.
- Native confirmation discloses raw Git text, attributes and no filter execution/LFS resolution. A configured filter does not silently transform or block explicitly reviewed raw text. Existing LFS-pointer and non-UTF-8/NUL refusal remains.
- Internal synthetic-reader initializer supplies unspecified metadata only for isolated tests; production initializers always query real Git attributes.

## Evidence
- RED: new real-Git fixture failed compilation because consent lacked attributes.
- Focused `rtk proxy swift test --filter StagedCandidateGateTests`: 7 passed, including changed metadata/no backend call, fresh raw-text consent, nonexecution sentinel, pointer refusal and revocation.
- Historical fixture strengthened with divergent committed/index attributes; passed in full regression.
- Full `rtk proxy swift test` passed Core 254 + App 35 = 289 tests.
- Independent static review found no important findings: consent equality, preflight actor revocation, fixed-commit attribute source and nonexecution policy checked.
- `rtk proxy bash scripts/build-app.sh` passed production compilation, local ad-hoc signing and Info.plist checks; not notarized or GUI-accepted.

## Limits
Blob/attribute reads are sequential, not an atomic Git snapshot against hostile concurrent writers. Repository-local attribute overrides follow existing readers' semantics. Native GUI and actual provider acceptance remain unverified. No smudge/clean/textconv, LFS resource resolver, checkout/index writes, download or external request was performed by tests.
