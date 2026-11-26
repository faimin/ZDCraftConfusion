# Closed-context Objective-C selector rewriting (in progress)

Explicit generateContext Core API; existing single-file generate unchanged. No native/header application approval yet.

Missing generateContext RED compilation observed. Implementation freezes bounded manifest, tokenizes import-blanked analysis bytes, dumps each private .m AST, applies ordered file attribution, requires one mangled method owner per selector across scope, deduplicates header edits, globally unique replacements and full lexical accounting. Schema-2 mapping scope binds sorted paths/original hashes; schema-1 rejected. Original and overlay compiler checks run in private context; source/root rechecked before returning candidates. Existing conservative dynamic/protocol/category/property/family restrictions retained.

First end-to-end fixture reached generic CandidateApplication with invalidConfiguration: header candidates are intentionally rejected by that gate's .m-only policy. This is not permission to relax generic syntax approval. Ruling: assert that refusal and use internal root-bound ChangeStore transaction only for synthetic apply/restore evidence. Public context-specific approval/native review remains unimplemented; returning candidates is not application authority. Cost: Core generated headers cannot yet be applied through native UI.

Focused rerun pending: shared-header declaration/implementation/second-TU message, stable mapping reuse, private context compile, no writes before fixture transaction, exact restore and schema downgrade rejection. Added unrelated-owner/dynamic-selector/stale-header negative fixture. No full/package/review claims for this transformation yet. Prior 328-test/package evidence covers AST helper only, not generateContext.

Focused `rtk proxy swift test --filter ObjectiveCSymbolToolTests` returned successfully: all 5 tests passed (0.866s), including the cross-file generation/reuse/compile/transaction-restore fixture and unrelated-owner/dynamic/stale-input refusals. Full regression and release package now running. Header candidates intentionally remain rejected by the generic public application gate; no native end-to-end completion claim.

While those runs execute, strengthened the existing fixture with exact expected replacement bytes for every file (not only compilation/restoration), plus forged scope, duplicate/empty replacement components and collision mapping refusals. These additional assertions are not yet covered by a completed run; no production edits since the full/package runs began.

Full regression returned successfully: Core 293 / 69 suites + App 37 / 10 suites = 330 tests. This run predates the strengthened assertions; their focused rerun is separate. Release package result not yet received. Dedicated context application tests now added separately and awaiting missing-type RED; not included in this evidence.

Release package returned successfully for generateContext production revision: build/ad-hoc signature/Info.plist checks passed. Strengthened focused rerun was blocked by the newly added missing ObjectiveCContextApplication type; it did not exercise symbol assertions. Joint rerun now running after gate implementation. Gate production code is not covered by earlier package/full evidence.

Joint focused run subsequently passed all 11 tests across symbol/context-application/AST suites, including strengthened exact byte/mapping assertions. Dedicated Core gate now supports explicit reviewed header application; generic CandidateApplication remains unchanged. Native integration still open. New combined full/package runs pending.

Combined full regression passed 333 tests (296 Core + 37 App), now including strengthened byte/mapping assertions and dedicated gate tests. Combined Release package pending. No native integration or independent-review claim.

Combined Release package subsequently passed production build/ad-hoc signature/Info.plist checks for the same production revision. Core closed-context generation/application prerequisites verified; native integration and broader Objective-C project semantics remain incomplete.
