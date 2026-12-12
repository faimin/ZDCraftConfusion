# Rule alignment validation — 2026-12-11

The implementation in this continuation is complete for the documented changes,
but complete runtime parity with the reference is not established.

- Full Swift Testing run passed **107 tests**. Command:
  `rtk proxy env CLANG_MODULE_CACHE_PATH="$PWD/app/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/app/.build/ModuleCache" swift test --package-path app --cache-path app/.build/swift-cache --disable-sandbox`.
  Output is in `rule-alignment-tests.log`. Two opt-in provider smoke tests return
  without provider calls by default; no real AI was called in this run.
- `rtk cargo build --manifest-path app/Cargo.toml` passed. Cargo is the existing
  packaging shim; the desktop application is Swift 6 and SwiftUI.
- `rebuild_check` passed the build and actual-window screenshot checks.
  The image is **2048×1640**, reported about **80%** likeness to its selected
  reference. Opened and visually compared with the original dark workbench:
  navigation, tab row, grouped controls and log panel remain visible and aligned.
  The native toolbar placement is an earlier explicit user-requested change.
  Saved image: `shots/rule-alignment-final.png`.
- The checker read **176 mechanics values**, all sourced and eight estimated.
  It explicitly did **not** measure runtime mechanics against these values,
  and says another builder turn cannot resolve that automatic comparison.
  No repeated attempt was used to turn this incomplete result into a pass.
- `rtk proxy bash app/scripts/build-app.sh --package-existing target/debug/ConfutionAppReal`
  packaged the native app. `rtk proxy codesign --verify --deep --strict app/Confution.app`
  passed.
- The original resource, staged executable resource and packaged app resource
  have identical o200k_base SHA-256:
  `446a9538cb6c348e3516120d7c08b09f57c36495e2acfffe59a5bf8b0cfb1a2d`.
  The upstream MIT notice is present in the packaged resource bundle.

The review fixes were observed failing and then passing: remote Pod-name
collisions at the AppState entry point; moved Xcode source basenames; pointer
property/custom accessor protection; finite naming-pool exhaustion. Additional
regressions cover inherited Swift exposure, retained-backup exclusion,
case-sensitive scan extensions and raw local-agent source extraction.

Unverified comparisons remain: exact large-file parser/merge and URL suffix
edge cases, file concurrency, custom word-list persistence, dynamic Ruby
Podfiles, injection randomness/templates, CodeSwitch, real provider generation,
and all-page minimum-window rendering. The actual Dart launcher could not
write its toolchain cache; escalation returned `approval request failed`.
Dart response rules and isolated analyzer rejection/restoration were tested
without bypassing that denied action. See the remaining `rule-parity` unknown
`unk_b7b02d8db509c342` and the detailed evidence documents.

## File scheduling continuation — 2026-12-11

Implemented bounded selected-HTTP-provider file concurrency (1...30), ordered
per-file chunks, main-actor outcome commits and serialized compilation swaps.
Cancellation does not accept late results; success resets completion-order
consecutive failures;15 failures cancel pending work and stop new submissions.
Rate-limit sleepers recheck shared actor history rather than replacing it.
Local interactive agents and standalone GGUF remain explicitly serial.

Independent review found4 lifecycle issues; all reproduced RED then fixed:
pre-launch process cancellation, post-shutdown ACP continuation registration,
pending/late permission writes, and Apply/Retry modifying active-run state.
Five isolated lifecycle tests and7 scheduling/rate/cancellation tests added.
Full suite119 passed (concurrency-tests.log); live agent smoke tests remain
opt-in and were not enabled. Native build, packaging and strict signature pass.

Craft check: build pass; real native screenshot pass2048×1640, about80% likeness
to its automatically selected reference. Opened shots/concurrency-final.png
and compared to the original basic/execution views; no new clipping observed
on the default page. Per-page minimum-window runtime rendering remains unknown.
Mechanics179 sourced values/8 estimated are readable; no automatic runtime
behavior measurement is available. Two new native scheduling decompilations
waited300 seconds each then timed out; exact original multi-API scheduling
and previous complex-input differences remain unverified.


## Start entry and vocabulary continuation —2026-12-11

The production Start entry now re-scans the selected project using a snapshot
of provider, blacklist, skip count and incremental selection. Restored settings
no longer require an invisible manual scan prerequisite; missing directories,
empty eligible selections, model stages and failures appear in Execution Control.
No automatic fallback to an unrelated cloud/provider is allowed.

Codex/Claude diagnostics and final unterminated output are drained before exit.
Review-driven regressions reproduced TERM-ignoring wrapper/child cancellation
and ACP stderr pipe saturation; process-group escalation and independent bounded
diagnostic draining fix both. ACP completion/failure awaits output consumption.
The reviewer re-read final changes and found no remaining must-fix issue in scope.

Swift generation now loads the original eight vocabulary filenames on every
mapping generation, seeds missing files only, strips/filter-empty lines and
preserves order/duplicates/existing empty files. The selected folder persists.
ARM instruction/constants evidence and Ghidra timeout limitations are recorded
in MECHANICS.md; this does not establish full original runtime equivalence.

Final full suite131 tests passes in startup-tests.log. Cargo/native build,
packaging and deep/strict signature verification pass. rebuild_check passes
build and native120-frame screenshot2048x1640 (~80% automatic likeness).
Opened shots/startup-final.png and compared original execution/Swift/settings:
shared dark navigation, blue controls and bottom log remain consistent. The
fresh screenshot is the default basic page; execution/Swift minimum-window
rendering is still unverified because a separate GUI launch was previously denied.
Mechanics182 values/8estimated are readable but unmeasured at runtime, and the
checker says another builder turn cannot resolve this automatic comparison.
Real provider generation, full scheduler, complex chunks/merges/URL suffixes,
Ruby dynamic syntax, injection/CodeSwitch and Unicode/random naming parity
remain unverified. Flutter-path incremental scanning continues the previous
native-only behavior; expanding that boundary needs original evidence.
