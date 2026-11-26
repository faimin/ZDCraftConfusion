# Injection path filters implementation plan

> Execute inline with TDD under the approved continuous completion roadmap (item 5). No new external effects.

**Goal:** Add deterministic include/exclude path glob filters to injection ratio planning and its native controls.
**Design:** Existing prefix exclusions remain compatible. Empty includes allow all language-eligible paths; otherwise any include must match. Any exclude wins before ratio ranking. Root-relative slash-separated patterns support `*` and `?` inside one component and standalone `**` for zero or more complete components. Matches are case-sensitive and Character-based. No regex, bracket expressions, escapes, absolute paths or traversal. At most 64 patterns total, 256 UTF-8 bytes each, with a shared 4,000,000 DP-cell budget; exhaustion refuses the whole plan rather than truncating it. Filters affect ratio planning only, not explicit single-file selection or symbol-level injection.

Alternatives: arbitrary regex offers more syntax but exposes unpredictable matching cost; platform glob APIs introduce platform-dependent path semantics. Bounded component DP keeps semantics explicit and requires no dependencies. This is an implementation choice under existing scope, not a new user requirement.

## Tasks
- [x] Add failing Core tests for recursive/zero-depth globs, component boundaries, Unicode, include/exclude precedence, ranking order and malformed/oversized refusal. Missing API compile failure observed before implementation; initial 2 tests subsequently passed.
- [x] Add `includingPatterns`/`excludingPatterns` default-empty arguments to `SwiftInjectionPlan.select`, backed by a bounded path matcher. Apply before seeded ranking.
- [x] Add newline-separated native include/exclude fields and invalidate plans when edited; show an explicit failure instead of silent empty plan on invalid filters.
- [x] Run focused/full tests, independent static review, release build/signature checks; update remaining register and commit locally. Review CRLF defect reproduced RED and fixed; final Core 264 + App 35 = 299 passed, post-fix release build/ad-hoc signature/Info.plist checks passed.

Review focus: malformed wildcard placement; Unicode character semantics; recursive zero-component matches; aggregate budget failure; stale plans after native filter edits. No model/network/download/project writes or MLX. GUI acceptance remains separate.

Review fix: CRLF is one Swift Character, so forbidden-character checks could miss it. Added dedicated regression, observed expected-throw failure, then switched forbidden syntax validation to Unicode scalars. Final post-fix 299-test suite and package passed; earlier 298-test green run and package do not include this fix.
