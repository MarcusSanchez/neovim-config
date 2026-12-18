-- Diagnostics that shouldn't render.
local M = {}

--- gopls' `shadow` analyzer reports every shadowed variable as an info
--- diagnostic (blue squiggle + sign). Shadowed variables are already painted
--- a distinct colour through the @lsp.typemod.variable.shadowing.go
--- semantic token (plugins/catppuccin.lua), so the diagnostic is noise.
local function is_shadow(d)
  return d.source == "shadow"
    or d.code == "shadow"
    or (d.message and d.message:find("shadows declaration", 1, true) ~= nil)
end

--- Something unused (or never reached), JetBrains style: no squiggle,
--- sign, float or count, just the code itself painted gray. Errors stay
--- errors: an unused variable or import in Go, an unused local in Zig,
--- doesn't compile.
---
--- Most servers tag these "unnecessary" (TypeScript, Rust, C/C++, Python,
--- Lua, gopls' own); the rest are known by what they say: golangci-lint's
--- `unused` linter and staticcheck's U1000, rustc's unused_* and dead_code
--- lints (including their untagged "prefix it with an underscore" hints),
--- ESLint's no-unused-vars, and Gleam's "Unused ..." warnings.
local function is_unused(d)
  if d.severity == vim.diagnostic.severity.ERROR then
    return false
  end
  if d._tags and d._tags.unnecessary then
    return true
  end
  local code = type(d.code) == "string" and d.code or nil
  if d.source == "unused" or code == "U1000" then
    return true
  end
  if d.source == "rustc" and code and (code:match("^unused_") or code == "dead_code") then
    return true
  end
  if code == "no-unused-vars" or code == "@typescript-eslint/no-unused-vars" then
    return true
  end
  return d.message ~= nil and d.message:match("^Unused %a") ~= nil
end

--- The gray: a namespace of extmarks per diagnostic namespace, so each
--- source's set replaces only its own paint.
local paint = {} ---@type table<integer, integer>
local function paint_ns(ns)
  paint[ns] = paint[ns] or vim.api.nvim_create_namespace("unused_symbols." .. ns)
  return paint[ns]
end

local function resolve(bufnr)
  return (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
end

local function repaint(ns, bufnr, unused)
  bufnr = resolve(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local pns = paint_ns(ns)
  vim.api.nvim_buf_clear_namespace(bufnr, pns, 0, -1)
  for _, d in ipairs(unused) do
    pcall(vim.api.nvim_buf_set_extmark, bufnr, pns, d.lnum, d.col, {
      end_row = d.end_lnum or d.lnum,
      end_col = d.end_col or d.col,
      hl_group = "UnusedSymbol",
      -- over treesitter (100) and semantic tokens (125)
      priority = 150,
      strict = false,
    })
  end
end

--- The diagnostics to keep from a set, and the unused ones painted. A
--- hint that starts where an unused report does goes with it (Gleam's
--- "You can safely remove it.").
local function split(diagnostics)
  local keep, unused, at = {}, {}, {}
  for _, d in ipairs(diagnostics) do
    if is_unused(d) then
      unused[#unused + 1] = d
      at[d.lnum .. ":" .. d.col] = true
    end
  end
  for _, d in ipairs(diagnostics) do
    local companion = d.severity == vim.diagnostic.severity.HINT and at[d.lnum .. ":" .. d.col]
    if not (is_shadow(d) or is_unused(d) or companion) then
      keep[#keep + 1] = d
    end
  end
  return keep, unused
end

M.is_unused = is_unused
M.paint_ns = paint_ns

--- Filter every diagnostic set, whoever sets it (language servers,
--- nvim-lint), and keep the gray in step: a set replaces it, a reset
--- clears it.
function M.setup()
  vim.api.nvim_set_hl(0, "UnusedSymbol", { link = "DiagnosticUnnecessary", default = true })
  local set, reset = vim.diagnostic.set, vim.diagnostic.reset
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.diagnostic.set = function(ns, bufnr, diagnostics, opts)
    local keep, unused = split(diagnostics)
    repaint(ns, bufnr, unused)
    return set(ns, bufnr, keep, opts)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.diagnostic.reset = function(ns, bufnr)
    for pns_of, pns in pairs(paint) do
      if ns == nil or ns == pns_of then
        local bufs = bufnr and { resolve(bufnr) } or vim.api.nvim_list_bufs()
        for _, b in ipairs(bufs) do
          if vim.api.nvim_buf_is_valid(b) then
            vim.api.nvim_buf_clear_namespace(b, pns, 0, -1)
          end
        end
      end
    end
    return reset(ns, bufnr)
  end
end

return M
