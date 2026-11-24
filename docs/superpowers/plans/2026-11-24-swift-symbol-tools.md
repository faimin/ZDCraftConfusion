# Compiler-backed Swift symbol tools

Continue inline under approved functional design §6–7 and completion roadmap, no further phase approval. Existing feature branch; no dependency downloads, source uploads or real-project writes.

## Design
Use installed compiler JSON AST, with USR-resolved declaration references and bounded local source token positions, not global replacement. Operate on one standalone standard-library module (up to 32 files/4 MiB, 1 MiB each). Compile private originals and candidates. Reject imports, macros, attributes, escaped/unicode identifiers and ambiguous symbol-name occurrences. Initial class rewriting requires every lexical use to be accounted for by an AST type-expression/declaration; annotations/unsupported references block rather than guess. Methods preserve argument labels; overloads require unique names in this restricted profile. Dynamic/protocol/override/public interfaces are protected. Mapping is schema-versioned and bound to stable compiler USRs, original names and scope digests. Source bytes are rechecked; output goes to existing explicit batch review/apply/restore, never automatic writes.

## Tasks
1. TDD compiler AST mapping generation/reuse, comments/literals, references, collision/dynamic refusal, compile fixture and restoration.
2. Native class/method module panels with prefix, mapping JSON import/export, explicit generation and existing review gate.
3. Full suite, independent review/fixes, release package and honest limitations ledger. Remaining OC/Pod/MLX and integrated acceptance remain separate exit criteria, not erased by this implementation.

## Decisions
- Compiler JSON is version-dependent: fail closed if expected nodes/ranges missing, never silently fall back to regex.
- Restrict scope rather than run project plugins/scripts implicitly; costs framework/project coverage.
