return {
  "nvim-treesitter/nvim-treesitter",
  opts = {
    -- LazyVim would set every treesitter buffer's fold expression to its
    -- own; folds come from crease.nvim (plugins/crease.lua), which uses
    -- treesitter's levels itself until the language server's ranges
    -- arrive
    folds = { enable = false },
    -- Go and Rust indent with Neovim's own scripts (GoIndent, cindent-based
    -- GetRustIndent): treesitter's indent walks the whole syntax tree after
    -- every edit, 10-15 ms per re-indent on a 4000-line file, and `:`,
    -- `(`, `}`, `o` all re-indent (tests/bench). gofmt / rustfmt settle the
    -- layout on save either way.
    indent = { disable = { "go", "rust" } },
  },
}
