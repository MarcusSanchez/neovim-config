-- Loaded into the Neovim being measured (tests/bench/driver.lua). Times
-- each key from the moment it reaches Neovim to the end of the redraw
-- that shows it: what typing feels like, minus the terminal's own drawing.
local B = {
  presses = {},
  processed = {},
  samples = {}, -- key reaches Neovim -> its redraw ends
  handling = {}, -- key read -> redraw starts: the key's own work
  drawing = {}, -- the redraw that shows it
  keys = {}, -- { key, ms } per sample
  ns = vim.api.nvim_create_namespace("bench"),
}
_G.BENCH = B

local now = vim.uv.hrtime

-- A key is processed when Neovim reads it from typeahead (keys a mapping
-- produces have no `typed` and don't count).
vim.on_key(function(_, typed)
  if typed and typed ~= "" and #B.presses > 0 then
    local p = table.remove(B.presses, 1)
    p.read = now()
    B.processed[#B.processed + 1] = p
  end
end, B.ns)

-- The end of a redraw: every processed key is now on screen.
vim.api.nvim_set_decoration_provider(B.ns, {
  on_start = function()
    B.redraw_t = now()
  end,
  on_end = function()
    if B.open_t and not B.open_drawn then
      B.open_drawn = (now() - B.open_t) / 1e6
    end
    if #B.processed > 0 then
      local t = now()
      local start = B.redraw_t or t
      for _, p in ipairs(B.processed) do
        B.samples[#B.samples + 1] = (t - p.t) / 1e6
        B.keys[#B.keys + 1] = { p.key, (t - p.t) / 1e6 }
        B.handling[#B.handling + 1] = math.max(0, start - p.read) / 1e6
        B.drawing[#B.drawing + 1] = (t - start) / 1e6
      end
      B.processed = {}
    end
  end,
})

function B.press(key)
  B.presses[#B.presses + 1] = { key = key, t = now() }
  vim.api.nvim_input(key)
end

function B.idle()
  return #B.presses == 0 and #B.processed == 0
end

function B.reset()
  B.presses, B.processed, B.samples, B.handling, B.drawing, B.keys = {}, {}, {}, {}, {}, {}
end

--- The latencies so far, and how many keys never got a redraw.
function B.take()
  local out = {
    samples = B.samples,
    handling = B.handling,
    drawing = B.drawing,
    keys = B.keys,
    missed = #B.presses + #B.processed,
  }
  B.reset()
  return out
end

--- Open a file, timing the :edit itself (profiled into `prof`) and the
--- first redraw after it.
function B.open(path, prof)
  B.open_t, B.open_drawn, B.open_cmd = now(), nil, nil
  vim.schedule(function()
    require("jit.p").start("Fi1", prof)
    local t = now()
    vim.cmd.edit(vim.fn.fnameescape(path))
    B.open_cmd = (now() - t) / 1e6
    require("jit.p").stop()
  end)
end

function B.opened()
  return { cmd = B.open_cmd, drawn = B.open_drawn }
end

-- Every treesitter query lookup, timed, with who asked: the first lookup
-- of a language's query reads and compiles its files.
B.queries = {}
do
  local query = vim.treesitter.query
  local get = query.get
  query.get = function(lang, name)
    local t = now()
    local q = get(lang, name)
    local ms = (now() - t) / 1e6
    if ms > 1 then
      local info = debug.getinfo(2, "Sl") or {}
      local site = (info.short_src or "?"):gsub("^.*/lazy/", ""):gsub("^.*/runtime/lua/", "")
        .. ":"
        .. (info.currentline or 0)
      B.queries[#B.queries + 1] = ("%6.1f ms  %s %s  (asked by %s)"):format(ms, lang, name, site)
    end
    return q
  end
end

function B.take_queries()
  local q = B.queries
  B.queries = {}
  return q
end

-- Every Lua autocommand handler on the events typing, moving and opening
-- fire, timed: wrapped again before each scenario, so handlers a plugin
-- adds later (blink on its first insert) are counted too.
local EVENTS = {
  "InsertEnter",
  "InsertLeave",
  "InsertCharPre",
  "TextChangedI",
  "TextChangedP",
  "TextChanged",
  "CursorMovedI",
  "CursorMoved",
  "ModeChanged",
  "WinScrolled",
  "SafeState",
  "BufEnter",
  "BufWinEnter",
  "BufReadPost",
  "FileType",
  "CmdlineChanged",
  "CmdlineLeave",
  "BufWritePre",
  "BufWritePost",
}
local wrappers = setmetatable({}, { __mode = "k" })
B.handler_ms = {}
function B.wrap_autocmds()
  for _, ev in ipairs(EVENTS) do
    for _, a in ipairs(vim.api.nvim_get_autocmds({ event = ev })) do
      local cb = a.callback
      if type(cb) == "function" and not wrappers[cb] then
        local info = debug.getinfo(cb, "S")
        local src = info.short_src:gsub("^.*/lazy/", ""):gsub("^.*/nvim/lua/", ""):gsub("^.*/runtime/lua/", "")
        local label = ("%s %s:%d"):format(ev, src, info.linedefined)
        local function wrapped(args)
          local t = now()
          local r = cb(args)
          local e = B.handler_ms[label] or { 0, 0 }
          e[1], e[2] = e[1] + (now() - t) / 1e6, e[2] + 1
          B.handler_ms[label] = e
          return r
        end
        wrappers[wrapped] = true
        if pcall(vim.api.nvim_del_autocmd, a.id) then
          vim.api.nvim_create_autocmd(ev, {
            group = a.group,
            pattern = (not a.buflocal and a.pattern ~= "*") and a.pattern or nil,
            buffer = a.buflocal and a.buffer or nil,
            once = a.once,
            desc = a.desc,
            callback = wrapped,
          })
        end
      end
    end
  end
end

--- The handlers that took longest since the last call (crease.nvim's
--- left out: it is measured on its own).
function B.take_handlers(n)
  local list = {}
  for label, e in pairs(B.handler_ms) do
    if not label:find("crease", 1, true) then
      list[#list + 1] = ("%5.1f ms over %3d calls  %s"):format(e[1], e[2], label)
    end
  end
  B.handler_ms = {}
  table.sort(list, function(a, b)
    return tonumber(a:match("^%s*([%d.]+)")) > tonumber(b:match("^%s*([%d.]+)"))
  end)
  return vim.list_slice(list, 1, n)
end

function B.prof_start(file)
  require("jit.p").start("Fi1", file)
end

function B.prof_stop()
  require("jit.p").stop()
end

--- CPU time used so far by this process, in ms.
function B.cpu()
  local r = vim.uv.getrusage()
  return (r.utime.sec + r.stime.sec) * 1000 + (r.utime.usec + r.stime.usec) / 1000
end

--- Every open handle by kind; open timers by the code that made them
--- (tests/bench/timers.lua), with how many are running and which repeat.
function B.handles()
  local T = _G.BENCH_TIMERS or { sites = {}, repeats = {} }
  local kinds, by = {}, {}
  vim.uv.walk(function(h)
    local kind = h:get_type()
    kinds[kind] = (kinds[kind] or 0) + 1
    if kind == "timer" then
      local site = T.sites[h] or "made before the trace"
      local e = by[site] or { site = site, open = 0, active = 0, ["repeat"] = {} }
      by[site] = e
      e.open = e.open + 1
      if h:is_active() then
        e.active = e.active + 1
        if h:get_repeat() > 0 then
          e["repeat"][#e["repeat"] + 1] = ("%d ms (started at %s)"):format(h:get_repeat(), T.repeats[h] or "?")
        end
      end
    end
  end)
  local list = vim.tbl_values(by)
  table.sort(list, function(a, b)
    return a.open > b.open
  end)
  return { kinds = kinds, timers = list }
end

--- How many handlers run on the events every keystroke can fire.
function B.handlers()
  local out = {}
  for _, ev in ipairs({
    "CursorMoved",
    "CursorMovedI",
    "TextChanged",
    "TextChangedI",
    "InsertCharPre",
    "ModeChanged",
    "WinScrolled",
    "SafeState",
    "BufEnter",
    "CursorHold",
  }) do
    out[ev] = #vim.api.nvim_get_autocmds({ event = ev })
  end
  return out
end

function B.lazy()
  local stats = require("lazy").stats()
  local plugins = {}
  for name, p in pairs(require("lazy.core.config").plugins) do
    local loaded = p._ and p._.loaded
    if loaded and loaded.time then
      plugins[#plugins + 1] = { name, loaded.time / 1e6 }
    end
  end
  table.sort(plugins, function(a, b)
    return a[2] > b[2]
  end)
  return {
    startuptime = stats.startuptime,
    count = stats.count,
    loaded = stats.loaded,
    plugins = vim.list_slice(plugins, 1, 10),
  }
end

function B.servers()
  local names = {}
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    if c.name ~= "copilot" then
      names[#names + 1] = c.name
    end
  end
  return names
end

function B.messages()
  return vim.api.nvim_exec2("messages", { output = true }).output
end
