# Local Pod rename implementation evidence

This record describes `Sources/ConfutionApp/PodRenameRules.swift` and its filesystem
tests. It distinguishes recovered behavior from implementation safeguards and
extensions; it does not establish complete parity with the reference application.

## Reference and evidence

- Static target: `reference/analysis-input/confution-inner.bin`, target
  `t_969f10a67b5c`, SHA-256
  `969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d`.
- Saved successful Ghidra output:
  `reference/decompiled-batch2/managers_pod_rename_manager.execute_rename.c`
  and `managers_pod_rename_manager.execute_rollback.c`.
- `execute_rename` is at `0x100bff014`; existing pseudocode evidence is
  `ev_790ab5fc1636953f82d867ec5c670c8752449dfb4177cad4a4506d1f1091889f`,
  also indexed in `MECHANICS.md`.
- Fresh pseudocode attempts for `rename_local_pod_source` and
  `replace_imports_in_content` timed out. The details below use saved Ghidra,
  static ARM instructions, indirect symbols and embedded constants, rather than
  claiming successful fresh decompilation. No reference executable was launched.

## Recovered rules used

- Local source and installed Pod directories are distinct operations.
  `rename_local_pod_source` starts at `0x100bf8924`. The ARM path manipulation
  near `0x100bf96...` replaces slash/name and name/slash fragments. When unchanged,
  `_OS_PATH_DIRNAME` at `0x100bf9df0` and joins near
  `0x100bf9e30`–`0x100bf9e48` construct a sibling directory with the new name.
  Thus `../Vendor/Legacy` becomes `../Vendor/Modern`; it is not moved into
  the project's installed `Pods` directory.
- `_rename_subdirectories` at `0x100bf3450` compares directory names for equality
  (`_RICH_COMPARE_EQ_NBOOL_OBJECT_OBJECT` at `0x100bf391c`).
- `_rename_source_files` at `0x100bf5a38` uses a substring check for the filename
  base: the call at `0x100bf65d0` reaches stub `0x101cf0d50`, whose indirect
  symbol/GOT entry `0x101d10850` resolves to `_PySequence_Contains`.
  Consequently `LegacyHelpers/LegacyService.hpp` keeps its directory name but
  becomes `LegacyHelpers/ModernService.hpp`.
- Embedded source extensions include `.c`, `.hpp`, `.h`, `.pch`, `.swift`,
  `.mm`, `.cpp`, `.m`. Project-processing extensions include `.pbxproj` and
  `.xcconfig`. Project exclusions include `.git`, `Pods`, `.svn`, `Carthage`,
  `.framework`, `.xcframework` and `.bundle`.
- Constants and docstrings identify Swift imports, Objective-C imports,
  generated `-Swift.h` headers, podspec names and dependencies, source/PCH paths,
  and literal Podfile declarations and `:path =>` / `path:` forms.
  `MDPBindSwiftService` and `MDPBindGoto` replace the third Pod argument while
  preserving the second Swift class argument.
- Constant-bin mapping uses VA base `0x101dc8000`, file offset `30539776`;
  the Pod manager group begins at file offset `36571385` / VA `0x1023888f9`.
  Useful anchors include `MDPBindSwiftService` at `0x102388c40`, `Carthage` at
  `0x10238902b`, `.framework` at `0x102389037`, and
  `prefix_header_contents` at `0x1023892e6`.

## Implemented safeguards and extensions

`execute(root:pods:)` accepts the full declaration list, independently filters
selected changed local Pods, and rejects destination names already declared by
local or remote Pods. Remote Pods remain read-only even when selected manually.
Missing sources, duplicate mappings, directory overlaps, existing outer/nested
destinations and invalid names are checked before changing original files.
Existing destinations are never deleted to make room.

Before mutation, the implementation saves complete local/installed source copies,
original changed-file bytes and a manifest under
`.confution-backups/pod-rename-UUID`. It writes text and moves children before
parents. A later failure reverses completed moves and restores original bytes;
rollback failures are included explicitly in the error with the retained backup
path. These transactional backups and automatic recovery are implementation
safeguards; the reference's separate reverse-rename rollback does not prove this
same failure behavior. Backup trees are excluded from subsequent processing.

Path-token rewriting in `.pbxproj` and `.xcconfig` updates moved source basenames
as well as exact directory/module names, including
`$(SRCROOT)/Local/Legacy/LegacyClient.h`. Includes and `.hpp` references are handled
consistently with renamed source files. These are conservative consistency
extensions where the original exact text patterns remain partly unresolved.
Class symbols such as `LegacyClient` in an implementation body remain unchanged.

## Validation and limits

The focused command on December 11, 2026 was:

```sh
rtk proxy swift test --package-path app --cache-path app/.build/swift-cache --disable-sandbox --filter podRename
```

All 10 matching tests passed: nine owned helper tests plus an AppState integration
test. The helper tests cover actual local source moves, imports/dependencies/PCH
and macro updates, comments, remote/excluded trees, final changed-file paths,
external sibling sources, binary preservation, outer/nested/name collisions,
missing sources, a real late installed-directory move failure with restoration,
substring filenames versus exact directories, and Xcode basename references.
The last regression first failed both `.pbxproj` and `.xcconfig` expectations,
then passed after the path-token change. Tests use isolated temporary fixtures;
they do not invoke external AI or the reference program.

Limitations remain: Podfile rewriting supports literal declarations and paths,
not arbitrary evaluated Ruby, interpolation or dynamic expressions. Names must
be ASCII identifiers; case-only renames are rejected. Relevant text must be UTF-8.
Source roots must be real directories, and child symbolic links are skipped.
Installed-copy discovery uses the selected project root's `Pods` directory,
rather than the reference's arbitrary multiple `pods_roots` input. Rewrites are
text based, not a Ruby or Xcode AST. `.podspec.json`, modulemaps, lockfiles and the
entire generated CocoaPods dependency graph are not rewritten. CocoaPods
integration must be regenerated and the actual consumer project compiled after
renaming; the helper does not automatically run `pod install` or claim build
parity.
