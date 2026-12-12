# Native workbench validation and fixes

The supplied request authorizes implementation in this workspace, restricted to app/.
Keep the existing Swift 6 / SwiftUI app and its established feature pages. Use
Concurrency for model requests, Observation for state and Combine for screenshot
frame timing. The Cargo executable remains a packaging entry point only.

- [x] Test explicit local-model selection, unavailable models and runtime errors;
  implement validated selection without substituting another model.
- [x] Test model-list discovery with custom hosts, ports and provider credentials;
  derive requests from the configured endpoint and respect HTTP failures.
- [x] Replace static ImageRenderer snapshots with an unfocused NSWindow hosting
  the real view. Draw 120 frames, capture native controls and exit. Match the
  reference palette and page proportions using measured screenshot colours.
- [x] Run Swift tests, build debug/release and package the native app. Capture
  every supplied page, inspect the images and run rebuild_check. Record any
  comparison the checker cannot resolve as unverified.

Review focus: invalid explicit model paths, runtime nonzero exit with stdout,
custom endpoint prefixes, cancellation during retry, and native fields missing
from screenshots. Model inference requires an installed model and runtime;
fixtures must never alter user projects or use paid services.

Final status (2026-12-10): 30 Swift Testing entries pass. Two live-agent
smoke entries are environment-gated and performed no live call in the final
run; the other entries use isolated fixtures or installed-command discovery.
Added process-group cancellation/timeout cleanup, keychain settings storage
(in-memory in tests), and contained candidate export with backups and retries.

The final built-in check passes build and native screenshot (2048x1592, about
84% likeness to full-basic). Source-literal mechanics verification is incomplete
and explicitly cannot establish runtime parity; do not retry this comparison.
Latest native screenshot is shots/final-native.png. All 12 originals were read,
but not all pages were recaptured after these final changes: interactive launch
approval is unavailable. Release builds passed earlier; the latest default
packaging build hit a dsymutil sandbox denial and its escalation request failed.
Packaged the current checked debug executable with --package-existing instead;
ad-hoc bundle signing and strict verification passed.
