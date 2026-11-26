# Flutter execution consent

Continue approved roadmap item 7 inline with TDD. No actual Flutter invocation, UI wiring or dependency downloads.

Design: public prepare/confirm/discard actor gate; public preparation describes root, runtime, checks and candidate path/effective hashes. Actor privately retains exact immutable project/candidates. Nonempty checks required. Prepare reads bounded/hash-bound project inputs without execution; runtime regular-file metadata identity (resolved path/device/inode/size/mtime) is captured. Confirm consumes matching approval before preflight, requires explicit trusted-execution risk acknowledgement, rechecks runtime identity then calls existing private-copy validator. Replacement preparation revokes prior approval; discard is id-specific. No durable execution permission. Core validator becomes internal to avoid public bypass.

Ruling: defer process-group ownership changes — current direct-child reaping permits group-ID reuse, so naive negative-PID kill is unsafe. Gate explicitly discloses descendant/network/arbitrary-write limitations and stays out of native UI; costs delayed native execution integration.

- [x] RED: prepare never executes; acknowledgement/id/discard/replay refuse; matching approval invokes fixture; changed runtime/source refuse. Missing gate compile failure then initial 2 passed.
- [x] Implement gate, evidence and metadata identity checks, bounded read-only input preflight; restrict validator public entry. Additional same-content root replacement regression RED→GREEN; bind resolved root/device/inode. Final focused 3 passed.
- [x] Focused/full regression, review and production packaging; record actual results. Full Core 267 + App 35 = 302 passed; subsequent strengthened 4-test suite passed; independent review no high/medium finding; production/ad-hoc signature/Info.plist passed. Concurrent preparation handshakes and root mutation between commands remain test gaps.

Runtime identity is not executable-content authentication, script-interpreter/SDK/dependency identity or protection against hostile replacement after final check. No sandbox/offline or descendant cleanup claim.
