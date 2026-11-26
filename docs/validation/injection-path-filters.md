# Injection path filters

## Scope

Injection ratio planning accepts optional include/exclude root-relative globs. `*` matches zero or more characters within a component, `?` one Character, standalone `**` zero or more complete components. Includes are ORed; exclusions and legacy prefix exclusions win before seeded percentage ranking. Matching is case-sensitive and uses Swift Character equality (canonical Unicode equivalence), not byte matching. Empty include lists preserve existing eligibility; Objective-C remains explicit opt-in.

Filters are restricted to 64 combined patterns, 256 UTF-8 bytes each, and 4,000,000 aggregate DP cells per plan. Unsupported syntax, traversal, invalid components or exhausted work budget reject the entire plan. There is no regex, filesystem access or source parsing in the matcher. Pattern evaluation uses sorted unique paths so input ordering cannot alter budget outcomes. This is path-level planning, not symbol filtering or a security boundary on explicit single-file actions.

The native panel accepts one pattern per line, ignores empty lines, clears old plans when filters change, and displays a fixed failure message rather than silently treating invalid filters as no matches. Existing explicit review/application gates remain unchanged.

## Verification

- RED: focused test compile failed because includingPatterns/excludingPatterns arguments did not exist.
- Initial focused `rtk proxy swift test --filter InjectionPathFilterTests`: 2 passed. Existing unrelated unused JobStatus expression warning in WorkbenchSessionTests.swift:52 was observed; not changed in this slice.
- Pre-review-fix full `rtk proxy swift test`: Core 263 + App 35 = 298 passed, including aggregate budget and component-depth assertions. This run predates the new CRLF regression and must not be treated as final post-fix evidence. Release packaging pending.
- Independent review found embedded CRLF bypassing Character-based forbidden-newline validation. Dedicated regression reproduced RED (expected throw, returned empty plan), then validation changed to Unicode scalars. Post-fix full `rtk proxy swift test` passed Core 264 + App 35 = 299, including the CRLF regression. Rebuilt release pending. This principally affects direct Core callers because the UI splits input lines.
- Initial release build/ad-hoc signature/Info.plist checks passed before the CRLF correction; not final post-fix package evidence.

Native GUI layout/VoiceOver acceptance remains unverified; compilation/model tests do not establish it. No MLX, downloads, provider requests or real-project writes.

Final post-fix release: `rtk proxy bash scripts/build-app.sh` passed production compilation, local ad-hoc signing, signature verification and Info.plist validation. Not notarized. Final regression is 299 tests, not the pre-fix 298 count.
