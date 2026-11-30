# Swift symbols: system imports and plain strings (2026-11-30)

Widens the restricted standalone compiler-backed Swift class/method rename profile (`SwiftSymbolTool`) so ordinary files that import Foundation or contain simple strings are no longer refused outright.

## Behavior
- Imports: only leading, column-0, whole-line `import <Module>` for `Swift`, `Foundation`, `Dispatch`, `Darwin`. Refused: any other module (UIKit/AppKit/local modules), `import struct …`, submodule imports, indented imports, imports after other code, trailing code on the import line. Import lines are never edited; compiler dumps and the final typecheck run against the SDK as before.
- Strings: single-line `"…"` literals without interpolation are skipped; escapes `\0 \\ \t \n \r \" \'` and `\u{1–8 hex}` are accepted, others refused. Interpolation, multiline (`"""`), raw (`#"`), unterminated strings and regex/division `/` stay refused. Identifier-like words inside every string are collected; if any name selected for renaming appears in any string, the run refuses with `.ambiguousReference`, because the string may be a runtime lookup (for example `NSSelectorFromString`).
- Review fix: `\u{…}` escapes are decoded into string words (`"F\u{6F}o"` is `Foo`), and any use of string-to-symbol runtime lookup APIs (`NSClassFromString`, `NSSelectorFromString`, `NSProtocolFromString`, `NSStringFromClass/Selector/Protocol`, `Selector`, `classNamed`, `objc_getClass`/`objc_lookUpClass`/`objc_getProtocol`/`objc_getRequiredClass`, `sel_registerName`/`sel_getUid`, `dlsym`) refuses the whole scope with `.unsupported`, because concatenated or formatted names cannot be followed lexically.
- Unchanged: protocols/extensions/overrides/`@objc`/`dynamic`/public/open, macros, `#`/`@` syntax and unresolved references remain refused. Native help text discloses the widened profile.

## Limits
- With Foundation imported, every compiler invocation rebuilds the SDK module cache inside the private temporary directory; the focused positive test took about 52 s. No persistent shared cache is used (tamper risk).
- Not project/import indexing: no local module imports, no cross-module references, no interface files.

## Evidence
- RED: allowlisted import fixture failed `.unsupported`; string fixture failed `.unsupported`.
- Focused: 3 `SwiftSystemImportTests` (Foundation/Dispatch method and class rename with import lines kept, typecheck, apply/exact restore; 8 refused import forms; strings with escapes/non-ASCII kept while methods rename, class name inside a string refuses, interpolation/multiline/unterminated/unknown escape refuse) plus existing 6 `SwiftSymbolToolTests`, 9 passed.
- Mutation checks: removing the module allowlist makes the refusal test fail (compiler failure instead of `.unsupported`); removing the string-name guard lets the class rename succeed; both restored byte-identical.
- Full regression at this production revision: Core 334 tests passed (536.120s); App had 1 failure in `SwiftSymbolPanelModelTests.unsupportedScopeNeverPublishesCandidatesOrApprovalAndResetKeepsMappingText`, whose fixture used `import Foundation` as its unsupported trigger and became supported by this change (intended behavior change). Fixture changed to the still-refused `import AppKit`; the full App target then passed 52 tests (22.617s) with unchanged production code. Release build (39.61s)/ad-hoc signature/Info.plist passed at the same production revision. Author self-review only.
- Review fixes (2026-11-30): RED regression tests reproduced each reported defect before the fix. Post-fix Full regression: `rtk proxy swift test` passed 392 tests (338 Core in 551.559s + 54 App in 22.236s). Release: `rtk proxy bash scripts/build-app.sh` passed Release build (38.72s), local ad-hoc signing and Info.plist check at the same production revision.
