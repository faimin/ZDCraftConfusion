# Installed Models Implementation Plan

> **For agentic workers:** Execute inline using executing-plans and TDD. Existing approval permits continuous work without repeated phase confirmation.

**Goal:** Discover explicitly selected installed model files without downloads or cache mutation, then connect validated runtimes to candidate generation.

**Architecture:** Read-only bounded inspector first, native selection UI second, runtime integration third. Discovery is never a promise of loadability or successful generation. Keep HTTP services and file-backed models separate.

**Tech Stack:** Swift 6, Foundation, SwiftUI, Swift Testing; macOS 15+.

**Spec:** `docs/superpowers/specs/2026-11-19-confution-functional-design.md` §8. Latest user explicitly requires all remaining modules plus direct installed-model usage.

## Global Constraints
- No model downloads, Python remote code, source uploads, credential-file scans or cache writes.
- Only user-selected GGUF files or local weight directories; no whole-home recursive scan.
- Bounded header/config reads, regular-file checks, report missing assets and unsupported formats honestly.
- Current shell PATH probe found no llama-server/llama-cli/ollama/mlx_lm; this does not rule out custom installation paths. Runtime selection must allow explicit paths.

## Review Focus
- Spoofed extensions must not imply a valid model.
- Weight tensors must never be loaded wholly merely to discover metadata.
- Symlinks for HF cache assets may resolve locally, but named weights must be regular readable files; never execute model code.
- Missing tokenizer/config/shards block loadability claims.
- Cancellation and entry/config limits bound directory inspection.

### Task 1: Read-only model inventory
- [x] Write `InstalledModelInspectorTests.swift` for GGUF magic/version/truncation, MLX candidates/missing assets, traversal in weight index, bounded config and cancellation.
- [x] Run `rtk proxy swift test`, confirm missing type failure.
- [x] Implement `InstalledModelInspector.inspect(_:)` using 24-byte GGUF header and <=1 MiB JSON config/index reads, <=10,000 direct directory entries. No architecture compatibility claim; safe tensor files alone do not prove MLX conversion.
- [x] Full test suite; create native `InstalledModelsView` under model settings with explicit file/folder selection and honest discovery-only status.
- [x] Review, package, document limitations. 101 tests passed; commit follows.

### Task 2: Real runtime integration
- [x] Implement owned-process lifecycle with coordinated reaping before model launch (also addresses Git PID signaling race). Direct child only; hard-bound kernel reap time not guaranteed.
- [ ] Add explicit llama.cpp runtime selection/probe and GGUF offline inference, bounded output/context/memory, cancel/unload. Never invoke a shell or download. **Partial:** explicit selection, help capability gate, read-only saved bookmarks and synthetic-prompt UI/backend added, 113 tests; real runtime version validation, memory budget and real model verification pending.
- [ ] Validate MLX Swift dependency/toolchain/license; add local-only loader and tokenizer resolution. No trust_remote_code or automatic remote fetch.
- [ ] Integrate backend selection into immutable source consent and candidate provenance; verify synthetic prompts against available real local models separately from fixtures. **Partial:** separate local consent gate and full/worktree UI integrated, existing candidate provenance/manual apply reused, gate identity tests pass. Actual model/runtime verification remains open.

## Remaining full product work (not replaced by this plan)
Git index/base blobs and safe filter support → scheduler/chunking/checkpoints/project validation → Swift/OC/Pod/Flutter → injection/steganography/loader → all-module integration and GUI/model validation. Each retains the approved parity matrix; no stub counts as completion.
