# Pod podspec file rename (2026-11-30)

CocoaPods resolves `pod 'X', :path => 'dir'` through `dir/X.podspec`. The logical rename (`PodRenameTool`) changes the Podfile name, `s.name` and imports but cannot rename files (ChangeStore is content-only), which left an inconsistent `Old.podspec`. This adds a separately reviewed, journaled follow-up step.

## Behavior
- `PodPathMoveTool.prepareSpecRename(root:localPath:oldName:newName:)`: pod names `[A-Za-z][A-Za-z0-9_]*`, case-insensitively different; `localPath` uses the 1–4 component move profile. Requires the Podfile to already contain exactly one line `pod '<new>', :path => '<localPath>'`, `<localPath>/<old>.podspec` to be a single-link regular file containing exactly one `s.name = '<new>'` line, and `<localPath>/<new>.podspec` to be absent. Nothing is written at preparation.
- Confirmation rechecks root and directory identities, exact spec bytes, absent destination and unchanged Podfile, writes a schema-3 journal (`kind: podspecRename`), then performs a no-replace rename and verifies the bytes at the destination.
- Recovery uses the existing move journal discovery, summaries, native recovery list and workbench. Restore verifies exact bytes at whichever location holds the file, refuses an occupied original path or external edits, is idempotent, and does not touch the Podfile (the logical rename is a separate ChangeStore transaction; restore order is the user's choice). Directory-move journals (schema 1/2) are unchanged; a journal with an unknown kind or invalid fields refuses.
- Native: after a successful logical rename the Pod panel offers "审阅 podspec 文件重命名"; the shared move sheet discloses the file-only rename and requires the same risk acknowledgement. The logical-rename description warns that `pod install` fails until the file is renamed.

## Limits
- Not one atomic transaction with the logical rename; two independent recoverable transactions. No CocoaPods/Ruby execution, no `.podspec.json`, no other file renames, no build acceptance.

## Evidence
- RED: missing `prepareSpecRename` compile failure (Core and native tests).
- Focused: 2 `PodSpecRenameTests` (refusal before logical rename and for wrong name/missing dir/equal names/traversal/invalid name/occupied destination; stale spec bytes refuse confirm; real `PodRenameTool` logical rename then file rename, schema 3, reopen summary, external edit refuses restore, exact idempotent restore; interrupted rename refuses squatted original then recovers) and native `logicalRenameOffersReviewedPodspecFileRenameWithRecovery` (offer after logical apply, acknowledgement required, rename, recovery list and restore), with existing Pod/move/workbench suites (Core 12, App 13).
- Mutation check: dropping the spec digest comparison lets a stale approval rename the file; restored byte-identical.
- Independent static review found that the logical-rename sheet's onDismiss reset cleared the follow-up offer; reproduced RED (reset after apply) and fixed: only name/mode edits or a new preparation clear it (extra native test `editingNamesDropsPendingPodspecRenameOffer`).
- An earlier run before the review fix passed 389 tests (336 Core + 53 App) with package checks. Final: Full regression: `rtk proxy swift test` passed 392 tests (338 Core in 551.559s + 54 App in 22.236s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (38.72s), local ad-hoc signing and Info.plist check at the same production revision. Author implementation; static review by a fresh-context reviewer, no GUI acceptance.
