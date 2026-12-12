# File concurrency continuation

Goal: make the selected API configuration's concurrency setting control actual
file work, retaining the original 1–30 clamp and per-file sequential chunks.
The existing evidence in MECHANICS.md records file-level scheduling from
get_concurrent_status and _create_session @0x10049f44c. Additional native
concurrency functions are being inspected before finalizing the rules.

Implementation: use a bounded structured task group. Each child produces one
immutable outcome; the main actor consumes outcomes to update candidates,
progress and consecutive failures. ProjectCompilation continues serializing
temporary source swaps. Local agents retain serial execution because their
interactive permissions and process handles are single-session facilities;
state that limitation in the execution log. GGUF also remains serial to avoid
loading multiple copies of model weights; HTTP model endpoints honor the cap.

Review focus: cancellation before accepting a candidate; no new files after
15 consecutive failures; successful completions reset that counter; chunks
within one file remain ordered; rate-limit waiters recheck shared state after
suspending; stopping cannot enable a new run before old work is cleaned up.

- [x] Prove current serial behavior with an overlapping-generation fixture.
- [x] Attempt native scheduling decompilation; both calls waited300s and timed out. Existing file-level/clamp evidence used; exact algorithm stays unknown.
- [x] Implement bounded file work and keep shared UI updates on the main actor.
- [x] Test cap, cancellation, failure threshold and original-source integrity.
- [x] Run the full Swift suite, native build, packaging and Craft screenshot check.

No real provider requests or user projects are used by these checks.

Independent final review found four important lifecycle issues. All reproduced
with failing isolated tests before fixes: cancelled-before-launch direct agent;
ACP request/restart after shutdown; pending/late permissions; Apply/Retry during
validation. Fixes latch process cancellation, reject closed/cancelled ACP work,
revoke permission sessions and block source/count mutations until cleanup ends.
Five lifecycle regressions now pass. No review findings remain deferred.

Implementation choice: preserve interactive-agent and standalone-GGUF serial
execution because process/permission ownership is single-session and standalone
GGUF copies model weights per process. HTTP local-model endpoints honor the
configured cap. This difference is logged and remains documented.

Final validation:119 Swift tests passed in concurrency-tests.log; cargo build
succeeded; app bundle packaging and deep strict signature verification succeeded.
Craft build and actual120-frame window screenshot passed (2048×1640); image
opened and compared to original full-basic/execution references and the previous
all-page review. Default basic page preserves the original sidebar/tabs/panels,
blue accent and log area; native title-bar toolbar is intentional per the user's
earlier request. Current screenshot copied to shots/concurrency-final.png.
Mechanics179 values readable,8 estimated; runtime equivalence is unmeasured
and checker explicitly says another builder turn cannot resolve that comparison.
No extra GUI launch, real provider request or real project write was attempted.
