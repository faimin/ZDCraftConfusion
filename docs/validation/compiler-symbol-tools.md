# Compiler symbol tools — restricted profiles

Native class/method panels now generate deterministic mappings and reviewed candidates. JSON mapping export/import is explicit copy/paste and source-scope-bound; no automatic persistence. Candidates flow through existing exact-byte batch review, explicit risk acknowledgement, backup journal and restore.

## Swift
Installed compiler JSON AST supplies USRs and source byte positions. Ordinary uniquely named class/functions are transformed only when every lexical occurrence is accounted for by declaration, resolved declref or exact compiler type expression. Comments are not replaced. Cross-file calls are updated; private file boundaries remain intact. Candidate module is typechecked before output.

Limits: 32 files, 1 MiB each and 4 MiB aggregate, <=500 mappings, bounded AST stdout and 60s per compiler subprocess. Original and projected replacement limits checked. AST traversal cooperatively cancels; byte-offset token dictionaries avoid repeated full-token scans. Shared compiler permit serializes Swift checks.

Unsupported: imports, attributes/macros, protocols/explicit conformances, inheritance-dependent interfaces, public/open/override/dynamic, extensions/typealiases, overload same-names, arbitrary annotations/type syntax not accounted by AST, Unicode/escaped identifiers, strings/regex, interface files. Compiler JSON is toolchain-version dependent; unexpected formats fail closed. Mapping imports do not establish arbitrary engineering correctness.

Review reproduced `Encodable.encode(to:)` renaming followed by synthesized witness (compiles but changes behavior). Explicit non-synthesized conformances are now rejected; regression RED→GREEN. Source-bound mapping reuse and cross-file compile/apply/exact restore fixture passed. This is not general Swift project parity.

## Objective-C
Clang JSON AST identifies method/message selector ranges; multi-argument labels rewritten in declarations, implementation and explicit messages, candidate syntax rechecked. Mapping retains original selector and source hash, including import/reuse API. Batch approval accepts only `.m` with Objective-C-bound result hash.

Closed profile: exactly one self-contained .m, 1 MiB; <=100 selectors, 16 MiB AST, 30s/process. No includes/preprocessing, headers/frameworks, superclass/protocol/category/property linkage, strings/character literals, runtime selector construction, arbitrary external calls or implicit collection enumeration. Ownership families alloc/new/copy/mutableCopy/init protected. Review identified preprocessing `%:` digraph and implicit enumeration/runtime/method-family hazards; guards now reject these. Digraph regression observed RED→GREEN. Multi-argument compile/apply/restore fixture and protocol refusal pass. Cross-file/headers/protocol/accessor/interface-file and runtime behavior acceptance remain OPEN.

## Validation
- Full `rtk proxy swift test`: 216 Core +20 App =236 passed.
- Prior full run failed existing `timeoutAndActiveCancellationReapOwnedProcessAndRemoveSource`: shared queue occupied by new compiler checks exceeded fixture's 3s startup expectation. Lifecycle test now injects isolated internal permit for active/queued cancellation phase; production defaults remain shared. Subsequent full run passed.
- Independent Swift and Clang reviews performed; no claim that compile success proves behavior.
- Deferred tests: expanded mapping fuzz/boundary cases, cancellation/stale UI handshake, protocol/ownership/runtime rejection variants, synthetic before/after executable behavior and manual GUI.

No user projects transformed, no uploads/downloads. MLX, Pod rename, full language tooling and integrated acceptance remain uncompleted; keep completion roadmap authoritative.

## Synthetic executable acceptance added
`CompilerTransformationAcceptanceTests` compiles/runs dedicated temporary Swift two-file class rename and Objective-C multi-argument selector rename fixtures before/after. Both retain stdout `42\n`, exit 0 and exact original hashes after shared transaction restore. Separate self-contained OC injection compiles/runs with `42\n` and restores exact bytes. Harness code/runtime allocation is outside transformation scope. These are actual installed compiler/runtime checks, not mocks; they do not generalize to framework/dynamic interfaces. Final suite after adding acceptance: 224 Core +21 App =245 passed. MLX subsequently removed by explicit user scope amendment; older paragraph above is historical.
