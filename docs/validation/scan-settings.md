# Portable scan settings

## Implemented
- Schema 1 JSON contains only scan extensions, exact excluded directory names, max file count and per-file byte limit. It contains no project paths/bookmarks, provider credentials, source, candidate progress or send/apply authorization.
- Import is bounded to 64 KiB and validates 1–20,000 files, 1–10 MiB per file, 1–64 lowercase alphanumeric extensions, up to 256 excluded directory names. Traversal/separators/control characters and unsupported versions fail closed. Invalid import preserves current settings.
- The workbench offers editable JSON and explicit import/export-for-copy actions. Settings affect the next explicit scan only; imports do not mutate an existing immutable snapshot or trigger scanning/network activity. Defaults remain unchanged; removing default exclusions deliberately widens scope, explained in the UI. Symlink avoidance and scanner entry budget remain unchanged.
- Session accepts a value-copy options parameter and validates before invoking the scanner. Invalid scan settings clear the old snapshot and report a failed scan rather than silently reuse defaults.

## Verification
- Core round-trip/invalid/schema/size/path/limits coverage, real isolated filesystem test for extensions and excluded directories through WorkbenchSession, App test for explicit import/invalid preservation/export.
- Independent review found startup read settings after job persistence suspension. A regression reproduced expanded scope RED, then capturing settings at method entry made it GREEN. Import may edit future settings during startup, never the requested scan; snapshot preservation is covered. A complete future-version envelope explicitly tests version rejection.
- `rtk proxy swift test`: **166 Core + 8 App = 174 tests passed**.
- `rtk proxy bash scripts/build-app.sh`: release app successfully packaged, local ad-hoc signature only.
- No real user projects modified or uploaded. GUI JSON editing/copy and rescan flows are not manually verified.

## Remaining
- This is scan-only portable configuration, not whole-application settings import/export. It does not persist settings across launch, save project bookmarks or offer direct file import/export. Broader settings, help/accessibility/log work and all language/injection/steganography modules remain tracked in the completion roadmap.
