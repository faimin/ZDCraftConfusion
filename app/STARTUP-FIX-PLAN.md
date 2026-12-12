# AI refactor startup repair

1. Reproduce the production Start entry with a restored configuration and an isolated fake agent; preserve real project sources.
2. Snapshot the chosen provider, root, blacklist and skip count; scan on Start, show preparation and validation reasons in the execution panel, keep cancellation active until cleanup completes.
3. Verify local CLI diagnostics and completion ordering with executable fixtures.
4. Continue an evidence-backed original rule alignment; keep unsupported equivalence recorded as unknown.
5. Run the Swift suite, build/package, and Craft screenshot comparison. Do not use live providers or bypass the previously denied direct GUI launch.

RED: RefactorStartTests reproduced all three startup defects before implementation on 2026-12-11.


Verified before final build: 131 Swift tests passed (`startup-tests.log`).
Production-entry fixtures prove restored-project start, stale-scan rejection,
startup cancellation, stderr/exit failure feedback and no cloud fallback.
CLI tests cover final unterminated stdout and stderr larger than pipe capacity.
Word-list tests cover strip/empty/duplicates, missing defaults, damaged UTF8,
saved folder restoration and reloading changed vocabulary during mapping generation.
No live provider request or user source mutation was required.

Final review reproduced two additional failures before fixes: TERM-ignoring CLI
wrapper/child required3 seconds to stop; ACP with131072 bytes of stderr could
not answer protocol initialization. Both regressions pass after group escalation
and concurrent bounded diagnostic draining. Final independent read-only review
found no remaining must-fix issue in this task scope.

Final validation2026-12-11: full Swift suite131 passed; cargo/native build,
packaged app and deep/strict signature verification passed. Craft rebuild_check
passed build and native screenshot2048x1640 (~80% automatic likeness). Opened
shots/startup-final.png and original execution/Swift/settings references; the
default page retains sidebar, dark surfaces, blue controls and stable bottom log.
The checker chose settings.png even though the build opens basic configuration;
this is not an execution-page runtime comparison. The changed execution and
word-list pages have production behavior tests and source review, not fresh
per-page GUI verification (prior direct GUI approval was denied).
Mechanics182 values/8estimated remain unmeasured against original runtime;
the checker explicitly cannot resolve this automatically. No live agents,
provider credentials, real user project writes or opted-in smoke tests were used.
