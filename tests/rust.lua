-- The Rust suite: the noise checker, gs symbol filtering and italics,
-- with rust-analyzer (tests/fixtures/rust).
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.suite("rust-analyzer", function(t)
  local dir = vim.fn.expand("%:p:h:h")
  local is_noise = require("util.noise").checker()
  local f = dir .. "/src/lib.rs"
  local res = {}
  for _, c in ipairs({ { 1, 7, false }, { 7, 0, true }, { 8, 3, true }, { 11, 4, true }, { 14, 7, true } }) do
    res[#res + 1] = tostring(is_noise(f, c[1], c[2]) == c[3])
  end
  t.check("noise checks", table.concat(res, ","), "true,true,true,true,true")
  local c = assert(vim.lsp.get_clients({ bufnr = 0, name = "rust-analyzer" })[1], "rust-analyzer never attached")
  vim.wait(60000, function()
    local r = c:request_sync("workspace/symbol", { query = "foobar" }, 5000, 0)
    return r and r.result and #r.result > 0
  end, 1000)
  vim.fn.maparg("gs", "n", false, true).callback()
  local function symbols_picker() -- not the explorer, which is a picker too
    return Snacks.picker.get({ source = "lsp_workspace_symbols" })[1]
  end
  vim.wait(2000, function()
    return symbols_picker() ~= nil
  end, 50)
  local p = assert(symbols_picker(), "no picker")
  vim.wait(10000, function() -- the picker's own first search, before the query
    return not p.finder:running()
  end, 100)
  p.input:set("", "foobar")
  -- rust-analyzer drops an in-flight workspace/symbol while it reloads
  -- after a watched-file change, which happens just after it starts: a
  -- search that comes back empty is run again, as a person would
  for _ = 1, 3 do
    p:find({ refresh = true })
    vim.wait(10000, function()
      return not p.finder:running() and p:count() > 0
    end, 100)
    if p:count() > 0 then
      break
    end
    vim.wait(1000, function()
      return false
    end)
  end
  vim.wait(500, function()
    return false
  end)
  t.check(
    "gs 'foobar' keeps only the handwritten one",
    table.concat(
      vim.tbl_map(function(i)
        return i.name .. "@" .. i.pos[1]
      end, p:items()),
      ", "
    ),
    "foobar@1"
  )
  p:close()
  -- a type used as a path qualifier is upright; a module qualifier is italic
  local function resolved(name)
    local n = name
    for _ = 1, 20 do
      local h = vim.api.nvim_get_hl(0, { name = n })
      if h.link then
        n = h.link
      elseif next(h) == nil and n:find("%.") then
        n = n:gsub("%.[^.]+$", "")
      else
        break
      end
    end
    return vim.api.nvim_get_hl(0, { name = n, link = false }).italic == true
  end
  local function italic_at(row, col)
    local info = vim.inspect_pos(0, row, col)
    for _, c in ipairs(info.treesitter) do
      if resolved(c.hl_group) then
        return true
      end
    end
    for _, tok in ipairs(info.semantic_tokens) do
      if resolved(tok.opts.hl_group) then
        return true
      end
    end
    return false
  end
  local usage = vim.fn.searchpos("Dongle::open()", "nw") -- the usage in use_it
  local m = vim.fn.searchpos("dongle::Error> { Dongle", "nw")
  local trow, tcol, mrow, mcol = usage[1] - 1, usage[2] - 1, m[1] - 1, m[2] - 1
  vim.wait(20000, function()
    return #vim.lsp.semantic_tokens.get_at_pos(0, trow, tcol) > 0
  end, 250)
  t.check("type as path qualifier (`Dongle::open`) upright", italic_at(trow, tcol), false)
  t.check("module qualifier (`dongle::Error`) italic", italic_at(mrow, mcol), true)
end, { timeout = 90000, deadline = 150000 })
