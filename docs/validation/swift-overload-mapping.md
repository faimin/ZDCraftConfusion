# Swift overloaded method mapping

## Scope
Existing standalone standard-library-only compiler profile now permits duplicate method base names. Every declaration still needs a distinct compiler USR, and every mapping replacement remains globally unique. Call sites are resolved from `declref_expr.decl.decl_usr`, never by replacing all tokens with the same spelling. Class duplicate-name restriction remains unchanged because its current type-expression matching is not scope-aware.

## Verification in progress
- RED observed: synthetic cross-file fixture compiles/runs with stdout `42`, then existing symbol engine throws `.unsupported` on three `answer` declarations (two overloads, one other owner).
- Added assertions for distinct USRs/names, exact mapping reuse, duplicate replacement rejection, before/after runtime output and transaction restore hashes.
- Added a same-spelling local-variable negative fixture: lexical occurrences without a method-USR edit must still block generation rather than silently rename unrelated identifiers.
- Independent static review found no actionable defect; reviewed mapping identity, fail-closed lexical accounting, imported mapping completeness and restricted-profile help. No generic/contextual/literal-inference equivalence guarantee is established.
- Focused symbol regression passed all 4 tests, including overload runtime/reuse/restore and existing protocol/ambiguity protections. That run predates duplicate-replacement and same-spelling negative-test additions; the full suite includes them and remains running.
- Full `rtk proxy swift test` passed Core 253 + App 35 = 288 tests, including duplicate-replacement rejection and the same-spelling local-variable refusal.
- `rtk proxy bash scripts/build-app.sh` passed production compilation, local ad-hoc signing and Info.plist verification. Not notarized; GUI acceptance remains separate.

## Remaining
Imports/framework/project indexes, protocol/dynamic/interface-file handling and broader identifier support are still open. This change does not permit opaque dependency compiler settings or execute project scripts. No GUI acceptance is inferred from model/compiler tests.
