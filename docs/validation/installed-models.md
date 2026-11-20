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
