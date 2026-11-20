# Installed model files

## Inventory slice (2026-11-20)
- Native model settings now separates HTTP services from explicitly selected local model files.
- GGUF discovery reads only the 24-byte header, checks magic/version 2 or 3; it does not claim tensor validity or complete metadata/shard validation.
- safetensors directory discovery reads bounded config/index JSON, identifies declared architecture, named shards and tokenizer presence. Does not equate generic HF weights with an MLX conversion and never executes model Python code.
- Limits: 1 MiB per JSON, 10,000 immediate directory entries. No recursive home/cache scan, downloads, copies or cache writes. Local symlinks support HF snapshot blob layouts; inventory is not a sandbox against hostile concurrent filesystem changes.
- `rtk proxy swift test`: **95 Core + 4 App = 99 passed**. `rtk proxy bash scripts/build-app.sh`: succeeded. Tests use synthetic weights, not real model inference.
- PATH-only runtime probe did not find llama-cli, llama-server, ollama or mlx_lm. Custom installs may exist; no broad disk scan performed.
- Independent review fixes: selection gets a fresh request UUID (same-path refresh and stale A/B/A progress); GGUF extension checked on selected name so extensionless HF blob symlinks work; assets opened read-only/nonblocking and descriptor-checked for regularity, without loading tensors. Added symlink and nonregular-asset regressions; GGUF symlink test observed RED before fix.
- Final `rtk proxy swift test`: **97 Core + 4 App = 101 passed**. Release app rebuilt successfully, whitespace check clean. Existing unrelated warning in `WorkbenchSessionTests.swift:52` (unused task result) remains.
- Deferred test gaps: entry limit, oversized index, mid-enumeration cancel, unreadable-permission fixtures, all malformed index names and UI freshness automation. Presence checks do not prove tokenizer/weight contents are valid.

## Still required
- Runtime path selection/probe, secure owned-process management, actual offline GGUF inference, MLX dependency/loader and tokenizer validation.
- File model backend integration with immutable source approval and candidate provenance.
- Saved security-scoped bookmarks, approved cache discovery and actual model generation validation. The current selection is session/view local and inspection-only.
- Manual GUI interaction and real model weight validation have not been performed.

## Explicit GGUF runtime slice (2026-11-20)
- Added `GGUFModelBackend`: explicit trusted llama.cpp executable, local file, offline flag, no inherited provider/loader environment, private 0700 prompt directory/0600 file, cleanup before completion, no cloud fallback. Nonstreaming bounded 1 MiB stdout, 4096 output tokens, 8192 context, 600s polling deadline; no hard memory budget yet. User executable is trusted, not network sandboxed. CLI-version compatibility and actual weights remain unverified.
- Native file-model tab exposes runtime selection and explicit fixed synthetic-prompt run/cancel only. No automatic process launch during discovery; source candidate integration and saved model/runtime bookmarks still pending.
- Added sole-reaper POSIX process runner and migrated Git querying to it. Spawn/signaling/waitpid are owned by one task, so a reaped PID is never signaled; errors/limits/cancel kill and reap before returning. Deadline bounds normal polling, not time blocked reaping a kernel-stalled process. Direct children only, not arbitrary descendant trees.
- Five real executable process tests cover argv/cwd, nonzero exits, output limit, timeout, pre/active cancellation and eventual child exit/reaping. Two GGUF adapter tests use synthetic model headers and a controlled executable, not real inference.
- Full `rtk proxy swift test`: **104 Core + 4 App = 108 passed**. Release package succeeded. Independent process review found pipe/standard-FD collision; pipe descriptors now duplicated above 2. Closed-standard-FD helper regression remains pending. Cancellation readiness waits for a parseable PID.
- Prior Git raw-PID reuse issue is addressed in the migrated runner under the sole-reaper assumption. Swift parse validator still uses Foundation/raw kill and awaits separate migration.
- Runtime review found stream cancellation does not join its producer. Added direct async `generateText` lifecycle boundary and switched UI to it; backend retains security-scoped access until process/prompt cleanup finishes. Added active-cancellation fixture asserting child disappearance and prompt-directory removal after the await returns. Stream API remains cancellation-request-only (as documented), so future candidate integration must not assume joined cancellation.
- Final suite: **105 Core + 4 App = 109 tests passed**; release rebuilt successfully. Actual CLI/model execution, CLI flag-version probe, full required-flag assertions, output-limit/failure prompt cleanup fixtures and closed-standard-FD helper regression remain pending. Fixed-length output is a safety cap, not proof a complete source candidate was generated.

## Capability gate and saved file configuration
- Each generation now first executes the selected trusted runtime's `--help` with 256 KiB stdout/10s polling limit, private HOME/TMPDIR and no model/prompt. Exact required long flags must be advertised before any source prompt file is created. Generated argv uses the same long options rather than unverified short aliases. This is capability advertisement, not version/identity authentication or real model validation.
- Local model configurations persist read-only security-scoped bookmarks for model and executable; explicit UI save/load, no startup execution. JSON schema v1, max 100 configurations/4 MiB; stale bookmark resolution fails for explicit reselection. Corrupt/newer existing data is not replaced. Saved configuration does not indicate generation success.
- Full suite: **109 Core + 4 App = 113 passed**; release package succeeded. Added probe fixtures (missing flags, substring lookalikes, nonzero help) and bookmark roundtrip/corrupt-store/duplicate tests.
- During verification, sampled another inherited Foundation `waitUntilExit` hang in Swift syntax validator's active cancellation test. Probe and parse now also use sole-reaper runner. The previously hanging test passes in full suite. No real model or login-Keychain writes used.
- Review corrections: generation now uses validated long flags (not unchecked aliases). Local store validates decoded names and nonempty/bounded bookmark fields without resolving every saved resource. Added semantic-corruption preservation regression RED→GREEN; independent duplicate/fresh-store and valid-save-over-corruption assertions now test distinct rejection paths.
- Final suite **110 Core + 4 App = 114 passed**, release package successful, whitespace check clean. Remaining: exact real CLI compatibility, stale bookmarks/OS permission UI/manual tests, full bookmark structural validity at load (resolution remains explicit), count/byte-limit boundary regressions and source-candidate integration.

## Local source consent and candidates
- Full/worktree-incremental candidate UI can select a saved GGUF configuration instead of a network provider. Separate confirmation lists exact model, executable, project and files and discloses local executable trust/temp-file handoff. No cloud fallback.
- One-shot local gate binds immutable scope and model/runtime device/inode/size/mtime preflight, invalidates replaced resources and consumes failed confirmations. Source bytes retain existing hash validation before generation. This is not executable authentication or adversarial TOCTOU protection.
- Local candidates reuse existing extraction/provenance, Swift parse-only checks, manual single-file backup application and restore; no automatic application. Cancellation of streaming generation requests producer cancellation, with producer-owned model/runtime access through cleanup; root access is consumer-owned as before.
- Two gate tests verify local scope, replaced executable rejection, once-only and discard behavior. Real CLI/model candidate generation and manual GUI flows remain unverified.
- Independent review: local execution must recheck saved configuration like remote execution. Confirm now reloads store and requires exact approved configuration (ID/name/bookmark bindings), discarding approval when absent/changed. Dedicated app-level removed-config race fixture remains a test gap.
- Latest full suite: **112 Core + 4 App = 116 passed**. Release packaging succeeded before the final saved-config comparison change; final full test run compiles both app and core. Local generation remains unverified with real weights/runtime; no source uploaded or real project modified.
