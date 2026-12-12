# Local agent execution repair

User authorization: investigate and repair all supported agent transports; preserve Full access, model/effort selections and native UI.

Observed: local prompts combine staged-file editing with API code-return instructions; every transport ignores returned source and accepts an unchanged staged file. Codex/Claude only inspect process status, and ACP ignores stopReason. ManagedSubprocess already closes stdin with /dev/null; Codex's additional-input notice is not evidence of a hang. Installed codex exec --help and official exec/src/lib.rs confirm explicit stdin `-` and --ephemeral support. The reported rollout-store error's internal cause cannot be established from the supplied log; do not alter ~/.codex or claim its database is repaired.

Design: Codex, Claude and ACP return one complete fenced source response, without requiring editing tools. Capture response separately from diagnostic/thought output; resolve only complete fenced source or a genuinely changed staged file for adapter compatibility. Aider retains its native file-edit contract with an edit-only prompt. An unchanged/missing response is a visible failure, never a successful candidate. Explicit terminal failures reject even partial file edits. Codex uses one-shot ephemeral execution and explicit prompt stdin; Claude also receives prompt through stdin. Preserve user login/config and existing process-group cancellation.

Implementation checklist:
- [x] Add failing production-path tests for response-only results, unchanged results and terminal failures across Codex/Claude/Aider/ACP, plus multiline stdin and one-shot arguments.
- [x] Separate agent delivery instructions from API rules; capture only assistant responses, validate terminal states and centralize result resolution.
- [x] Independently review; run full Swift tests, native/Cargo build, signature check and rebuild_check; open fresh screenshot against references.

Review focus: intermediate patch failures may recover; diagnostic prose must never become source; aborted ACP turns cannot accept partial files; unchanged responses must be reported; large multiline prompts must arrive intact without shell interpretation.

No live provider calls or real-project writes are needed for regression verification.


Validation: 154 Swift tests pass in `agent-execution-tests.log`; production-path fixtures cover returned source for Codex/Claude/ACP, no-op refusal for all four transports, terminal failures with partial edits, unchanged protected chunks plus changed implementation, and whole-file no-op rejection. Long multiline stdin and Aider message-file delivery/cleanup, CRLF responses and Markdown fences in source literals are covered. Review found fragment no-op and literal-fence issues; both were reproduced and fixed. Final independent review found no remaining must-fix regression.

Commands: `rtk proxy env CLANG_MODULE_CACHE_PATH=.../app/.build/ModuleCache SWIFTPM_MODULECACHE_OVERRIDE=.../app/.build/ModuleCache swift test --package-path app --cache-path app/.build/swift-cache --disable-sandbox`; `rtk cargo build --manifest-path app/Cargo.toml`; `rtk proxy bash app/scripts/build-app.sh --package-existing target/debug/ConfutionAppReal`; `rtk proxy codesign --verify --deep --strict app/Confution.app`. All passed. `rebuild_check` passed build and native 120-frame 2048×1640 screenshot (~80% automated likeness); opened `shots/agent-execution-final.png` and compared with original full-basic/execution/settings references. Sidebar, dark panels and fixed log region retain their existing layout; original branded graphics are not copied. Existing API-management removal and toolbar changes remain from prior user requests.

Checker limitation: mechanics sheet is readable (193 sourced values, 8 marked estimated), but runtime equivalence to the original is not measured; checker explicitly says another builder turn cannot resolve that automatically. No retry of this comparison. No live model calls, credentials, user config edits or real-project changes were performed. The exact upstream thread-store error cause and its disappearance on the user's account remain unknown (unk_02b980eaa77f1b26); original rule equivalence, real provider capabilities and prior full-page layout limits remain recorded separately.

Review baseline note for future work: ACP cancellation uses Foundation Process SIGTERM without process-group escalation; a custom TERM-ignoring adapter/descendant is not proven to stop fully. This existing lifecycle limitation was not introduced by this result-delivery repair. Direct managed subprocess cancellation tests remain green.
