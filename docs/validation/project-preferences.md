# Project preferences and scope amendment

Explicit save now persists versioned validated scan options and a security-scoped project bookmark in private application-support JSON. Startup restores settings and an optional recent-project action, never scans automatically. Reopening requires an explicit button. Corrupt/future schema, oversize/nonregular and unresolvable bookmark records are not silently overwritten. Saving settings before reopening the recent project preserves its selection. Startup loading gates settings editing/import/save to avoid replacing newer settings during suspension; bookmark creation balances scope access.

Core tests: settings/bookmark round-trip and explicit nil selection; invalid/future record preservation. Full suite 222 Core +21 App =243 passed. Independent review identified bookmark loss, startup settings race, bookmark validation and scope-access gaps; fixes included. Dedicated delayed-loader and sandboxed importer GUI tests remain open; do not infer sandbox acceptance from temporary-directory bookmarks.

User explicitly decided **not to use MLX** on 2026-11-24. Specs/roadmap amended; no MLX dependencies or model downloads. GGUF and existing local services remain local model scope.
