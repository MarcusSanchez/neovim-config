-- Folds: the language server's ranges, a closed fold drawn as the line of
-- code it would be, a caret that walks that line, searches that only
-- visit, and folds remembered by the text they hide. All of it is
-- crease.nvim, loaded from its working copy until it has a home.
-- (LazyVim's own fold switches stay off: plugins/lsp.lua, treesitter.lua.)
return {
  dir = "~/projects/crease/crease.nvim",
  name = "crease.nvim",
  lazy = false, -- files given on the command line fold as they open
  opts = {
    persist = {
      -- not this config's view of a file: floats, and a snacks picker's
      -- preview, which shows the file's own buffer
      skip_window = function(win)
        return vim.api.nvim_win_get_config(win).relative ~= "" or vim.w[win].snacks_win ~= nil
      end,
    },
    keys = {
      -- ,d folds the region at the cursor the way JetBrains does (an if
      -- branch, its else, wrapped parameters: each on its own), or opens
      -- the fold there. (za does the same: both keys are crease's
      -- toggle, as zc, zA and zC are crease's, which choose the region
      -- as ,d does.)
      toggle = { ",d", "za" },
      caret = {
        -- w/e/b are this config's own word motions: mapped in
        -- config/keymaps.lua, which runs them through the caret
        w = false,
        e = false,
        b = false,
        -- the WORD motions are moved as the word ones are (W back, E to
        -- the next start, B to the next end); they open a fold whose
        -- ` ... ` they cross and go on inside it, the way IntelliJ does
        W = "B",
        E = "W",
        B = "E",
      },
    },
  },
}
