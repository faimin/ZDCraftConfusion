# Objective-C closed source manifest (in progress)

Prerequisite only: internal frozen input manifest, not wired to ObjectiveCSymbolTool or native UI, not compiler verification and not cross-file rename completion.

Observed missing-type RED compilation in `ObjectiveCSourceManifestTests`. Initial implementation focused run passed 2 tests: shared-header snapshot/no-write/byte-preserving directive blanking/stale-header rejection, and closed import syntax/unknown/cycle/unreachable/duplicate/count refusal.

Implementation pins canonical root device/inode and reads bounded regular nonsymlink files. At most 64 ASCII-safe .h/.m paths, at least one .m, 1 MiB each/8 MiB aggregate, case-normalized path uniqueness, exact snapshot size/digest; no skipped files. Literal column-zero quoted #import to a listed local header only. Reject other directives, continuations, digraph/trigraph and block-comment ambiguity. Header graph must be acyclic and reachable from translation units. Analysis source blanks approved directives without changing offsets; original bytes retained for eventual private compilation. No compiler process or source write occurs in this helper.

Root replacement, snapshot-size mismatch, oversized metadata and skipped-input regressions added after initial focused command compiled; expanded focused and full regression pending. Existing unrelated WorkbenchSessionTests.swift:52 unused-expression warning persists. Release package not yet run for this helper. AST file attribution, compiler verification, mappings and candidate/application/restore integration remain unimplemented.

Expanded focused `rtk proxy swift test --filter ObjectiveCSourceManifestTests` returned successfully: all 3 tests passed, including root replacement with identical bytes and size/limit/skipped-input refusal. Full regression running; not yet claimed passed.

Release package launched. Fourth test added for aggregate 8 MiB bound, symbolic-link input and case-colliding manifest paths; added after full regression compiled, so the subsequent expanded focused command requires separate evidence. No production changes after initial GREEN implementation.

Full `rtk proxy swift test` returned successfully: Core 285 / 67 suites + App 37 / 10 suites = 322 tests. Includes the first 3 manifest tests; does not include the fourth aggregate-budget/symlink/case fixture. Expanded focused command and release package still pending. Internal helper remains unused by production transformation entry points.

Expanded focused `rtk proxy swift test --filter ObjectiveCSourceManifestTests` returned: all 4 tests passed, including aggregate 8 MiB budget, symlink refusal and case-colliding paths. Release package still pending. No production change after the full 322-test run; only the fourth regression was added.

Release `rtk proxy bash scripts/build-app.sh` returned successfully: production build, local ad-hoc signature verification and Info.plist checks passed. Author self-review only; not independently reviewed. This validates the internal prerequisite, not cross-file transformation integration or GUI behavior.
