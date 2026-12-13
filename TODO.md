# TODO

## LSP symbol source (architectural direction)

The in-process LSP extracts symbols with a line-based regex scanner
(`lua/verbose/index.lua`), augmented by a tree-sitter pass (`ts_augment`) for
Union declarations, Operator overloads, and generic `(Of T)` signatures. This is
deliberately Neovim-only and minimal — one repo, no compiler change, no IPC.

Deferred options, for when editing needs more depth or multi-editor support
becomes a real goal:

- [ ] **`verbose --symbols`** — have the VerBose compiler emit a machine-readable
      symbol/AST dump (JSON). The compiler is the single source of truth, so the
      dump stays in sync as the language evolves and any editor's tooling can
      consume it. Costs: a compiler-side flag + dumper in verbose-lang (routine
      bootstrap, written in existing syntax), a stable dump format, and a plugin
      consumer. Chosen over a separate server for minimalism.
- [ ] **Standalone `verbose-lsp`** — a dedicated language server (own repo/binary,
      LSP over stdio) for true multi-editor support (VSCode, Emacs, JetBrains...).
      The standard model (rust-analyzer, gopls, clangd). Heaviest: server
      infrastructure, process lifecycle, distribution, and a cross-repo contract.

Current decision: stay with the plugin-contained tree-sitter approach until usage
shows that compiler-resolved semantics (generic instantiation, overload
resolution on hover) or multi-editor reach justifies the extra machinery.