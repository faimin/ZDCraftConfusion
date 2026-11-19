# AI candidate pipeline validation

## Current scope

Core candidate extraction accepts plain text or one fenced source block and rejects ambiguous fences, NUL, empty and oversized output. Provenance retains provider UUID, model, template version and original hash without storing complete prompts. Syntax and semantic validation are explicitly **unverified**.

Sequential coordinator consumes explicit scanned paths, revalidates current source hashes before invoking the selected backend, bounds per-file input/output and returns per-file failures without writing source files. No provider fallback. Caller must obtain explicit source-transmission consent; no UI currently invokes this coordinator.

## Evidence

- Candidate RED: missing types; GREEN 58 tests.
- Coordinator RED: missing coordinator; GREEN 60 tests.
- Additional truncation/output-limit and pre-cancel queue regressions: full suite **62 tests / 14 suites passed**.
- `rtk proxy bash scripts/build-app.sh` succeeded.
- All generation uses synthetic backend and isolated project fixtures; no real source uploads or user project edits.
- Independent pipeline review found missing aggregate retention budget. Added default 32 MiB total retained replacements; after exhaustion remaining files are not transmitted. Failing aggregate test → fix → **63 tests / 14 suites passed**. Also reject invalid/overflowing limit parameters.
- Language-aware chunking, syntax/semantic checks, Diff/consent/apply UI, scheduling/retry and Git incremental selection remain unfinished.
