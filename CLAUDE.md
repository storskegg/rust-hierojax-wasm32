# Hieroxide

Team rules: ~/.claude-shared/inkhk3/notes/decisions.md; it wins where this file disagrees.

## Repo facts
- A Rust/WebAssembly port of hierojax by Dr Mark-Jan Nederhof. This is a public fork, GPL-3.0-only.
- `docs/` and `src/` are upstream's files. Only read them, never edit them. The parity tests compare against them.
- `crates/` holds the Rust crates. `tools/` holds the build, size and release scripts.
- `tests/` holds the test suites. `tests/README.md` describes each suite, the release order and the size limits.
- `CHANGELOG.md` is the changelog.
- `gh` has no default repository here, and the repo has an `upstream` remote. Always pass `--repo storskegg/rust-hierojax-wasm32`.
- Never run `tests/paths/selection.mjs` with `--clipboard`. It replaces the real clipboard.
- Never contact Dr Nederhof or the upstream project.
