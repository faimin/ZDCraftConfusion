# Swift scoped class mapping

Compiler USRs now distinguish classes with identical base spellings in separate scopes. Removed the old class-name global-uniqueness guard only; exact compiler type identities still select reference edits, globally unique replacement names avoid collisions, unaccounted lexical tokens refuse, and full candidate scope typecheck remains mandatory.

Regression first failed with `.unsupported`; initial constructor fixture then passed. Strengthened fixture gives each nested same-name class its own unique method, so a reference bound to the wrong replacement fails final typecheck. Covers mapping reuse and exact ChangeStore restore. Full regression with strengthened fixture pending.

Independent read-only review found no actionable issue. Optional class-specific same-spelling unrelated-variable negative fixture remains useful; analogous method test already checks lexical refusal. This does not enable typed annotations, framework/import/project indexing, protocols/dynamic/interface linkage or general class semantics.

Strengthened fixture passed in full `rtk proxy swift test`: Core 275 + App 35 = 310 tests. `rtk proxy bash scripts/build-app.sh` passed production build, ad-hoc signing/signature verification and Info.plist checks. This package predates the separately in-progress injection symbol filtering; it is evidence for scoped class mapping only.
