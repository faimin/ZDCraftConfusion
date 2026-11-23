# Explicit PNG resource application

## Implemented
- Native resource application review for single or multi-PNG generation. User supplies one existing project-relative PNG path per imported carrier, in input order. Original project bytes must match the imported carrier hash. Decrypted plaintext has no application path.
- Preparation binds root device/inode, bounded PNG previews and immutable replacements. Confirm consumes one UUID approval, rechecks root identity, then uses ChangeStore backups/journal. No implicit resource creation, moves, reference updates, build scripts or key storage. Per-file 32 MiB, replacement total 64 MiB, combined preview budget 128 MiB, 1–32 paths.
- Key/input/output changes invalidate approval. Project changes clear panel state. Sheet lists exact root/paths/size/hash; separate destructive confirmation. Failed multi-file commit may leave some resources applied; recovery discovers the persisted journal and restores with current-content hash checks. Not a filesystem-wide atomic operation.
- Stego-specific ChangeStore application enforces no-follow bounded regular-file reads at preflight and before each commit; root device/inode and non-symlink identity checked at entry, per preflight item and after commit hook/before replacement. Original ChangeStore public entry remains source-compatible.
- Root checks are path-level preflights, not descriptor-relative filesystem transactions. Hostile local path substitution between check and write, intermediate-directory races, unbounded legacy recovery reads, and externally mutated files during reads are not fully eliminated. Do not claim hostile-process TOCTOU protection. Application root identity must also be retained for future stronger recovery binding.
- Application coordinator lives under Changes rather than Steganography so local-development loader Pod stays independent of app/transaction code.

## Evidence
- Core tests verify two-file apply + exact byte restore, one-shot/discard semantics, original-content conflict, root replacement before confirmation, invalid/plaintext output refusal.
- Interrupted second commit leaves one original/one changed file; reopening store discovers journal and restores exact originals without any encryption key.
- Independent review identified root substitution during actual write and confirmation losing read bounds. Root substitution via existing beforeCommit hook reproduced RED; passing identity/limits through store made it GREEN. Oversized changed resource refusal covered via sparse file.
- App test verifies review does not write, key change blocks stale approval, confirmed apply records transaction, restore returns exact input bytes.
- `rtk proxy swift test`: **188 Core + 13 App = 201 passed**.
- `rtk proxy bash scripts/build-app.sh`: successful ad-hoc release package. No real project assets modified; UI resource sheet/recovery manual flow not verified.

## Remaining
Descriptor-relative secure commit/restore, GUI acceptance, reference/asset-catalog transformation, consuming app resource-pipeline behavior and optimizer stripping acceptance. Restore is accessible through existing Tasks and Recovery list; explicit refresh may be needed after returning from stego panel.
