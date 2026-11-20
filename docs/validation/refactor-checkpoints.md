# Refactor checkpoint core validation

## Local GGUF checkpoint integration
- Local consent gate now independently supports opt-in per-file persistence and resume. Provenance uses a sorted encoded hash of saved local configuration and model/runtime file identities (device/inode/size/mtime), avoiding a cloud provider facade. Changing runtime identity rejects resume. Does not hash large weight bytes or claim malicious-local TOCTOU resistance.
- Restored candidates count toward 32 MiB budget. Fresh local confirmation lists only remaining paths and persistence choice; confirm rechecks all live source, saved progress and selected asset identities after checkpoint I/O. No network backend or fallback involved. Existing worktree apply still requires separate preview/validation/approval.
- Real isolated shell fixture advertises required CLI flags and produces synthetic candidates: first file succeeds, second fails, resume processes only the second; source change after approval blocks execution and runtime replacement blocks resume. This is not real llama.cpp/model validation.
- `rtk proxy swift test`: **149 Core + 6 App = 155 passed**; release package built. GUI model-bookmark/real inference acceptance, staged/historical checkpoints, cross-process coordination and near-total budget fixture remain open.

## Explicit reviewed deletion
- Summary now includes SHA-256 of exact serialized record bytes. `delete` validates schema/regular-file status and expected revision before removing only UUID.json. Candidate updates between inspection and confirmation block deletion. Corrupt/future/symlink records are not silently removed; no recursive cleanup or secure-erasure claim.
- UI detail provides a separate destructive confirmation with project/model/progress. No approval or cancelled approval cannot delete; in-flight deletion cannot be interactively dismissed. Successful deletion leaves project, transaction backups and in-memory candidates untouched. Generation preparation is blocked while deletion approval is present.
- Two Core fixtures cover changed revision, unrelated record/source preservation, corrupt/symlink refusal and cancellation; one App fixture covers no approval/cancel/success and memory candidate retention. All fixtures isolated, no actual user checkpoint deletion performed.
- Final `rtk proxy swift test`: **148 Core + 6 App = 154 passed**. Release package and diff check succeeded. Hash check/removal serialize with this actor, not hostile external writers; no cross-process atomic compare-and-unlink claim. GUI manual flow remains unverified.

## Detail inspection and progress-race hardening
- Explicit detail action reads one validated record (not every candidate file in history). Shows root/model/provider UUID/template, original scope, completed count and candidate bytes. Does not open the project, return code bodies, restore candidates or grant permission. Stale detail results cannot survive reset or selection change.
- Reproduced checkpoint progress mutation after resume approval: prior confirm revalidated live source but ignored changed saved completion, leading to a repeated request before duplicate-write rejection. Confirm now compares remaining paths and exact restored candidates before calling backend. RED→GREEN regression proves zero backend calls. Separate live-source-after-approval regression also proves no sends.
- `rtk proxy swift test`: **146 Core + 5 App = 151 passed**. Release package built; fixtures only, no real requests. Near-total candidate budget stress fixture, explicit deletion UI and full GUI acceptance remain pending. Record checking remains preflight, not cross-process transactional locking.

This is a core persistence and coordinator integration slice, not a completed user-facing resume workflow.

- Schema 1, UUID filenames, bounded 48 MiB JSON reads, at most 20,000 selected files, 1 MiB per source/candidate and 32 MiB total candidates. Generated code is private local plaintext; no credentials, original source bodies or authorization are persisted.
- Records bind exact root URL/device/inode, selected paths/hashes/sizes and provider/model/template provenance. Resume checks actual source bytes, not merely a historical scan. Restored candidates remain unverified and carry no application approval.
- Atomic writes in a private directory; corrupt/future records are not overwritten by candidate updates. Duplicate completion refused. No cross-process writer coordination or malicious-local-user TOCTOU guarantee.
- Coordinator's optional awaited callback runs after candidate validation and before the next request. Callback failure stops the queue, rather than becoming a per-file failure. Default workflows do not opt into disk persistence yet.
- Tests first observed missing interfaces, then green. `rtk proxy swift test`: **140 Core + 4 App = 144 passed**. `rtk proxy bash scripts/build-app.sh` succeeded. No external provider calls or user project writes; fixtures use isolated temporary directories.
- Remaining: explicit UI persistence choice, history/deletion, fresh transmission consent for remaining files, overall resume budget, local/staged workflow integration and GUI acceptance.

## Remote working-tree UI integration
- Explicit default-off plaintext candidate persistence toggle, UUID history selection (names only, up to 1000), and manual UUID restore field. Requires selecting original scope and provider; model/template/root/live source identity checked. Corrupt entries remain on disk and fail on restore rather than being deleted.
- Consent preparation restores metadata/candidates without backend calls; confirmation shows restored count and exact remaining send paths. Approval is one-shot; confirm rechecks checkpoint/live source again. Restored candidates consume the shared 32 MiB candidate budget and retain no syntax/application permission.
- Normal and resumed runs await per-file persistence. Interrupted records remain available via list refresh; no automatic resume. Failed fresh runs may require pressing refresh to locate their new UUID. No delete UI or cross-process concurrency control yet; no local/staged integration or manual GUI acceptance.
- Three added tests cover partial completion with remaining-only scope, completed checkpoint fresh consent/discard, and corrupt-name listing preservation. `rtk proxy swift test`: **143 Core + 4 App = 147 passed**; release package built. No real provider requests used.
