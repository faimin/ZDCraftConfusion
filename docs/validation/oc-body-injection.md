# Objective-C method-body injection

## Implemented
- Separate compiler-AST-backed body engine for bounded self-contained `.m` files; direct `ObjCMethodDecl` / `CompoundStmt` byte ranges only. Interface declarations and ordinary C functions are not insertion sites.
- Deterministic seed/complexity, at most 100 bodies, 1,000,000-byte input and 1 MiB candidate bounds; repeated marker and unsupported input refuse generation.
- Original and candidate pass existing restricted Clang validation. Inserted `if (0)` blocks contain only unsigned local arithmetic and no calls. Original bytes are retained; line numbers/debug locations change.
- Snapshot reads use existing path checks, bounded regular-file loader and expected hash. Native single/batch preview and explicit backup application remain separate.

## Evidence
- Initial focused build failed on missing `ObjectiveCBodyInjection` (new API RED).
- After Core implementation, two Core tests passed and App body-mode test failed with no candidate (existing unsupported-mode guard RED).
- After native routing, focused run passed 3 Core + 4 App tests, including actual Clang compile/run before and after transformation (stdout `42\n`, exit 0), transaction restore with exact bytes, stale snapshot rejection, UTF-8/comment decoy braces, deterministic output and unsupported paths/preprocessing/no-method refusal.
- Full `rtk proxy swift test` passed: Core 250 + App 35 = 285 tests. This run precedes the additional boundary test below; product code is unchanged.
- Independent static review found no high-confidence correctness/security defect. Its coverage finding was addressed by replacing empty-source invalid-path fixtures with otherwise-valid method source and adding explicit complexity, UTF-8, input/output-size and 100/101-method tests. The subsequent focused run passed all 4 Core body-injection tests.
- `rtk proxy bash scripts/build-app.sh` passed production compilation, local ad-hoc signing and Info.plist validation. Not notarized; no GUI acceptance implied.

## Limits
No project/framework imports, arbitrary preprocessor configuration, Objective-C++ or universal behavior-preservation claim. No native GUI/VoiceOver evidence. This closes the restricted OC body-location gap, not all injection filters or all nine workstreams.
