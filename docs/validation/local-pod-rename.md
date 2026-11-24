# Literal local Pod logical/module rename

Native Pod panel provides old/new name input, static local-path scan, full per-file Diff, explicit risk confirmation, backup apply and shared restore. No Ruby evaluation, pod install, remote access or directory moves. Existing local directory and podspec filename remain unchanged and are disclosed in review.

Supported profile: single-quoted `pod 'Name', :path => 'relative/path'`, static platform/target/end nesting and one `Pod::Spec.new do |s|` block with unique allowlisted literal properties. Exactly one matching name assignment; duplicate names/module_name/complex Ruby refused. Remote declarations remain unchanged; selecting a remote dependency refuses preparation.

References: exact Swift import and OC import/module directive replacement. Scan includes source, PCH, interface/project/config/modulemap/plist/podspec/JSON/YAML/lock formats; remaining old-name text is a blocker, not guessed. Default metadata/dependency exclusions allowed; other incomplete scan entries fail closed. 1000-file/1 MiB file/8 MiB read budget and 16 MiB preview bound. Confirmation repeats bounded static analysis and requires identical original/replacement preview set before the root-bound transaction.

Review found and prompted fixes for intentional exclusion handling, duplicate/incompatible podspec names, omitted reference formats, stale context, stale navigation approvals and unbalanced DSL blocks. Happy-path test was RED before implementation; review follow-ups added rejection regressions but were not all observed RED first. Tests cover real Git metadata presence, modulemap added after approval, duplicate/module-name/out-of-block specs, literal apply/exact restore and remote/dynamic/outside-path refusal.

Final `rtk proxy swift test`: 220 Core +21 App =241 passed. This does NOT close directory moves, general podspec grammar, module/binding rewrites, CocoaPods build/behavior or manual GUI acceptance. No source uploads/downloads/user-project writes performed.
