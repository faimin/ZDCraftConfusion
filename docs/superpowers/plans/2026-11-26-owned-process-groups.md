# Owned process group cleanup

Continue approved process lifecycle/Flutter roadmap inline with TDD. Default runner remains direct-child-only. Optional `isolateProcessGroup: Bool = false` creates a new group atomically with posix_spawn. Group mode observes exit using waitid WNOWAIT, retaining the unreaped group leader PID until negative-PID SIGKILL cleanup, then waitpid. All exceptional exits also attempt signaling while leader is unreaped. Never signal after reaping/ECHILD. Originally proposed Flutter opt-in is superseded by the ruling below; no production call site opts in.

Alternative rejected: signal a remembered group after waitpid, which permits identity reuse. A supervisor helper is more portable but adds a second executable and lifecycle protocol. Darwin waitid observation keeps scope small.

Tests first: group descendant holding stdout after leader exit must be stopped promptly, and descendants must not complete delayed marker writes on cancellation/timeout/output overflow. Use isolated synthetic scripts, no actual Flutter. Preserve direct-child tests/exit codes/output. Full suite, static review and release verification required.

Limitations: group members only, not setsid/setpgid escapees; cannot reap grandchildren (OS reparents them), SIGKILL delivery not proof all grandchildren already reaped. Not a sandbox, resource quota or offline boundary. Native Flutter remains gated on dependency context and real lifecycle acceptance.

- [x] RED group cleanup tests: missing API compile failure observed.
- [x] Runner group mode (Flutter opt-in superseded/withdrawn): focused 3 passed after separating noisy-output 5s deadline from timeout 200ms fixture. First run hit timeout rather than expected overflow; no production change made for that fixture race.
- [x] Focused 4 and final full 307 tests passed; release/ad-hoc signature/Info.plist passed. Independent follow-up retains known P2 zombie-only EPERM availability limitation; no production caller enabled. Evidence: docs/validation/owned-process-groups.md.

Ruling (2026-11-27): withdraw Flutter opt-in after strict signal-error handling caused 5 Flutter assertions to fail in full regression (App 35 passed). Keep group mode optional and fail closed on ambiguous EPERM; do not mask permission failures or claim complete Flutter lifecycle. Costs deferred integration until zombie-only vs inaccessible-live-member handling is validated. Earlier focused 4 passed but did not cover fast external-command scripts adequately.
