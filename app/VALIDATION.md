# Validation — 2026-12-10

Implemented with Swift 6, SwiftUI, Concurrency, Observation and Combine.
The Rust executable is a packaging launcher only.

## Verified

- Swift Testing: 30 entries passed. Live Codex/OpenCode smoke functions are
  environment-gated and returned without live inference in this final run.
- Isolated behavior includes explicit GGUF selection, nonzero runtime rejection,
  custom discovery URLs/headers, API cancellation, process-group cancellation
  (including ignored TERM and redirected child output), timeout failure, large
  stdin/stdout, settings round-trip, contained exports and external symlink rejection.
- Built-in rebuild_check: build passed; actual native screenshot passed at
  2048×1592; approximately 84% likeness to full-basic reference.
- Screenshot inspected: shots/final-native.png.
- Bundle packaged from the latest checked debug executable. Local ad-hoc
  codesign and codesign --verify --strict passed. No notarization performed.

## Limits

- Mechanics sheet: 124 readable values; runtime equivalence to the original is
  unverified. Checker states another retry cannot resolve this comparison.
- No real GGUF model/runtime or local inference server was available in prior
  discovery. No paid cloud or real-model generation claim is made.
- Original light colours remain estimated; full CodeSwitchWorker equivalence
  is unknown. Candidate export is implemented and tested as rebuild behavior.
- All 12 supplied images were reviewed. Only the basic page was recaptured in
  the final native run; final all-page interaction/focus instrumentation remains
  unverified because interactive launch approval was unavailable.
- Earlier release build passed. Latest default .app build compiled and linked
  but failed generating dSYM under the sandbox; an escalation request failed.
  The bundle instead uses the final successfully checked debug executable.
- Keychain implementation is statically reviewed; round-trip tests use memory
  storage rather than a real user keychain.

## Artifact hashes

- target/debug/ConfutionAppReal: `a99ea2c14269d6cf1f748a3e113cbcde1372a8ec3c106c1106a80996c814e0e9`
- Confution.app/Contents/MacOS/ConfutionApp: `5f12d53d889991f7fba03142b2cc391a2a5c5eed558ea1c56cf413dadf0ca3f4`
- shots/final-native.png: `c09c6ce44dfa1e2d651f68dcd1e8d5bba0afc83bf0fc16121e77c55fa8e6af58`

## Layout repair — Pod and related pages (2026-12-10)

- Pod mapping header and rows share proportional columns within the available
  panel width; padding is included in each column. Paths truncate in the middle
  with hover help. Filter controls and actions wrap onto separate rows as needed.
- Shared fields can shrink inside their pane. Incremental preview uses a narrower
  flexible file list and a wrapping action toolbar. Swift project actions occupy
  their own row. Pod, incremental, Swift, OC and injection pages scroll vertically
  rather than compressing panels above the shared log.
- Fixed the steganography table header's additional width and wrapped its footer
  controls; bounded API/model labels and the model detection toolbar.
- `rtk cargo build --manifest-path app/Cargo.toml`: passed.
- `rtk proxy env CLANG_MODULE_CACHE_PATH=.../app/.build/ModuleCache
  SWIFTPM_MODULECACHE_OVERRIDE=.../app/.build/ModuleCache swift test --package-path
  app --cache-path app/.build/swift-cache --disable-sandbox`: 30 tests passed;
  the two live-agent tests remain environment-gated (no live inference).
- `rebuild_check`: build and native screenshot passed (2048×1592, ~84% likeness
  to full-basic). Opened the new screenshot and compared with the original's
  basic page. Preserved as shots/layout-check.png. Mechanics runtime comparison
  remains unverified; the checker says retrying cannot resolve it.
- Read-only layout review found no required corrections. Direct GUI screenshot
  launch for Pod was rejected with “approval request failed”; final Pod and
  other edited pages were statically reviewed, not recaptured interactively.
  Their default/minimum-window rendering remains an open validation question.
- Packaged the checked native debug executable using
  `rtk proxy bash app/scripts/build-app.sh --package-existing
  target/debug/ConfutionAppReal`; local ad-hoc signing and strict verification passed.

Current layout artifacts:
- target/debug/ConfutionAppReal: `a7863fe71b5a9dccfba0cc628a1d283b25921fdc7a7ea2002c4304c3482614d5`
- Confution.app/Contents/MacOS/ConfutionApp: `e69141d8261bf1c5c6ec2208bbd4c01aba8cf8fcd49cd69d5b2a6633cd8bab47`
- shots/layout-check.png: `56ab9d6418a01b096d66ac263346385f40ab6b155e31b811c3f78f0757062d52`


## Clear-log width repair and start-button investigation — 2026-12-11

- Opened attachments/picture-1.png, reference/full-basic.png and
  reference/execution.png. The user's empty log panel collapsed to a narrow,
  centered strip. All twelve reference images had been opened in earlier work.
- Added a native NSHostingView layout regression (no visible window and no
  screenshot substitutes). Before the fix it reproduced a panel width change
  from 732 to 102 points, with a 315-point horizontal shift after clearLogs.
- Fixed the shared log viewport, content stack and outer panel width constraints.
  The regression now verifies stable width, position and height through clearing
  and adding another message. No placeholder message is inserted into cleared logs.
- Full Swift Testing run: 31 tests passed. Two live-agent smoke functions remain
  environment-gated and performed no live inference.
- `rtk cargo build --manifest-path app/Cargo.toml`: passed.
- `rebuild_check`: build and native screenshot passed (1024×796, approximately
  84% likeness to full-basic); opened the fresh screenshot and compared the
  overall composition, palette and full-width log with the original reference.
  Saved as shots/log-width-fix.png. The clear-state regression is a native layout
  test; the checker screenshot itself contains startup logs.
- Original execution page construction at 0x101697bcc was decompiled, and the
  original execution screenshot confirms the start button belongs to
  全量混淆 → 执行控制 → 开始AI重构. FullExecutionView already has that button bound
  to startRefactor(source: "full"); no duplicate button was added to basic settings.
- Read-only code review found no substantive regression. Repackaged the checked
  native debug executable; ad-hoc signing and strict verification passed.
- Mechanics runtime equivalence remains unverified; checker explicitly says
  another retry cannot resolve this. Earlier outstanding questions (exact original
  light-theme colors, complete CodeSwitchWorker behavior and other page captures)
  remain outside this focused repair.

Current repair artifacts:
- target/debug/ConfutionAppReal: `9f896568d7642dc12888f92eae5649fa32572120b1d97b2cf482de37e4f81755`
- Confution.app/Contents/MacOS/ConfutionApp: `ad04bfd5de2ebde1164c2ab7d28fea17b10d7ccea082d371a05cfdea92c44e12`
- shots/log-width-fix.png: `0e8e84d37653a78a2bd9db4aefad4fb0cc5453e3ef449f58250a9b28ca850aea`


## Native window toolbar — 2026-12-11

- User requested moving Refresh/Save out of the area above navigation.
  WorkbenchView now declares native SwiftUI toolbar items at primaryAction,
  with SF Symbols, descriptive titles and hover help. Sidebar contains navigation
  and the existing appearance toggle. Reduced main content top padding from
  52 to 8 points and the sidebar heading's top padding from 29 to 8 points.
- Refresh uses the same per-section scan dispatch, extracted into
  AppState.refreshCurrentPage. Save still calls saveConfiguration. Added menu
  commands for Command-R (refresh) and Command-S (save configuration).
- Normal window uses unified toolbar styling. Screenshot window now embeds
  NSHostingController so it receives the same native toolbar as normal launch.
  No separate toolbar drawing or screenshot placeholders were added.
- `rtk cargo build --manifest-path app/Cargo.toml`: passed.
- Swift Testing: 31 tests passed, including clear-log layout regression;
  live-agent smoke functions remain gated. Existing unused runPrompt-result
  compiler warnings remain outside this layout change.
- `rebuild_check`: build and native screenshot passed (1024×820). Opened the
  fresh screenshot: refresh/save icons appear at the top right, old sidebar
  buttons are absent, and content/navigation use the recovered top space.
  Compared with previously reviewed original screenshots; the toolbar location
  is an intentional user-requested difference. Checker reports ~80% nearest
  reference/settings.png, although the screenshot is the full-basic page.
- Read-only review found no required corrections. Packaged the checked debug
  native executable; ad-hoc signing and strict verification passed.
- Old full-runtime-equivalence and other-page-capture limitations remain;
  no additional unresolved question was introduced by this relocation.

Current toolbar artifacts:
- target/debug/ConfutionAppReal: `c888d4f4a8e0317c8e952659bc7bd97cd43da71ffec0578750f9d290db72b52a`
- Confution.app/Contents/MacOS/ConfutionApp: `451ada5780296303a39a84bdd9eb93d5d4b76e8404b1c56ce74e0ad0172114b1`
- shots/native-toolbar.png: `1a55c5d3e70b34fdd4a23a32cfe713807a56bbf65b4228f12eb038e6071be454`

## Explicit model / agent choice — 2026-12-11

- Added native “本次使用” menu to API management and execution controls.
  Editing a saved configuration is independent from choosing the execution
  target. Cloud and local configurations show configured, incomplete or disabled
  states; incomplete/disabled entries cannot be activated. The active choice
  is saved; deleting it requires another explicit selection.
- Local agent identity and custom ACP command belong to each configuration.
  Selecting an agent from a cloud editor adds a local entry without replacing
  the cloud configuration. All refactor routes share the explicit active choice.
  Configuration, agent and runtime inputs are captured before asynchronous work.
- Version-one configuration migration preserves the previous target and agent
  settings. Version-two settings store editor and execution selections separately.
- Regression red/green: the old pipeline started disabled/incomplete configs;
  the new checks reject them before task launch. A real NSHostingView test also
  reproduced selection of another row overwriting its custom API URL, then
  passed after provider changes were confined to the field's Binding setter.
- `rtk cargo build --manifest-path app/Cargo.toml`: passed after final changes.
- Full Swift Testing suite: 38 passed. Live-agent smoke functions remain gated;
  this is not a live cloud/agent generation claim. Existing unused runPrompt
  result warnings and sandbox-disabled SwiftPM user-cache warnings remain.
- Read-only review found two issues (custom endpoint overwrite and an empty
  per-config agent selection falling back visually to Settings). Both fixed;
  final review reported no remaining blocking issues.
- Final `rebuild_check`: build and actual default-window screenshot passed,
  1024×820, approximately 80% nearest reference/settings.png. The actual picture
  is full/basic, with the previously requested native toolbar retained. Opened
  the new image and compared its navigation, tabs, panels, colors and log region
  to the supplied originals. Saved as shots/selection-workbench.png.
- Direct API-page GUI screenshot request failed at permission creation
  (`Rejected("approval request failed")`); no alternative GUI launch attempted.
  Actual SwiftUI views were additionally rendered offscreen with fixture data
  without creating a window: shots/api-cloud-edit.png and api-local-edit.png
  show local Codex remaining the task target while editing either row;
  shots/selection-288.png and selection-732.png check narrow/wide selector layout.
  Narrow panels place the management button on its own row. These offscreen
  images do not establish whole-window API-page behavior or open-menu rendering.
- Packaged the checked debug native executable into Confution.app; strict
  ad-hoc signature verification passed.
- mechanics.json now records 132 sourced values, including seven intentional
  interaction rules requested by the user. Runtime equivalence to original
  mechanics, all-page minimum-window behavior, exact original light colors and
  the complete original CodeSwitchWorker remain unverified. Checker explicitly
  says another builder turn cannot resolve its mechanics measurement comparison;
  that comparison was not retried as a way to claim equivalence.

## Resume verification — 2026-12-11, 10:58–11:00 local

- Reviewed the completed checklist, investigation handoff and open unknowns;
  the explicit model/agent selection implementation was already complete.
  No additional application behavior changes were necessary.
- Re-ran `rtk cargo build --manifest-path app/Cargo.toml`: passed.
- Re-ran the full Swift Testing suite: 38 passed, including routing, migration,
  disabled/incomplete configuration rejection, custom endpoint preservation and
  log layout regressions. Live-agent smoke functions remain gated.
- Re-ran `rebuild_check`: build and native default-window capture passed,
  2048×1640 pixels (Retina), approximately 80% similarity. Opened all twelve
  supplied reference images again and the fresh capture, confirming the retained
  dark palette, navigation, tabs and log layout. The native toolbar and explicit
  selection UI remain intentional user-requested differences.
- Refreshed and opened the fixture-only API editor images through the existing
  offscreen UI regression test; editing either cloud or local rows retains the
  selected local execution target. This does not verify a visible API window or
  expanded menus. Fresh default capture: shots/resume-verified-workbench.png.
- Repackaged the checked native executable and verified the app signature with
  `codesign --verify --deep --strict` successfully.
- Existing limits remain: real cloud/local generation, all-page minimum-window
  rendering and original mechanics equivalence were not established. The checker
  explicitly marks runtime mechanics comparison unresolvable by another builder
  turn; no retries were made to turn that unsupported comparison into a pass.
