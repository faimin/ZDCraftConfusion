# Objective-C body injection implementation plan

**Goal:** Extend approved injection scope with compiler-located Objective-C method bodies and native review, without enabling project scripts or imports.
**Architecture:** Keep append mode unchanged. A separate actor parses bounded self-contained `.m` input with Clang JSON AST, locates direct method compound statements, inserts unreachable unsigned-arithmetic blocks, and validates the result. All writes remain behind the existing candidate review/backup pipeline.
**Spec:** `docs/superpowers/specs/2026-11-19-confution-functional-design.md`, §5, §7; continuous execution authorized in completion roadmap.

## Constraints and review focus
- No MLX, downloads, network, real-project experiments or automatic application.
- Same 1,000,000-byte source / 1 MiB output / complexity 1...16 bounds as append mode.
- Reject imports/preprocessing, repeated marker, invalid UTF-8, invalid paths, missing bodies, malformed syntax and more than 100 method bodies.
- Compiler byte offsets, not textual brace matching; verify braces and bounds, ignore interface declarations and ordinary C functions.
- Preserve every original byte; no calls, volatile accesses, object ownership or arithmetic execution added. Source line/debug locations change; no general framework/project behavior guarantee.

## Tasks
- [x] Add failing deterministic multi-method/UTF-8/decoy-brace, refusal and no-write App tests; run focused tests RED.
- [x] Add `ObjectiveCBodyInjection.generate(source:relativePath:seed:complexity:)` and snapshot overload with bounded hash-bound reads. Validate original before AST invocation and candidate afterward.
- [x] Wire native body mode for `.m`, update accurate help and plan controls; retain explicit one-shot application.
- [x] Run focused tests, full `rtk proxy swift test`, release packaging and review; record actual results and remaining limitations.

Other eight workstreams remain open in the completion roadmap; this plan does not replace them or claim overall completion.
