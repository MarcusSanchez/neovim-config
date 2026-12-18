-- Runs in a bare Neovim (tests/bench/run.sh): starts the config under test
-- in a terminal, so it has a real UI and redraws as it would on screen,
-- drives it over its socket and reports what each kind of editing costs.
--
--   nvim --clean --headless -l driver.lua <work dir> <socket> [file ...]
local work, sock = arg[1], arg[2]
local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local given = {}
for i = 3, #arg do
  given[#given + 1] = vim.fs.abspath(arg[i])
end

local function out(s)
  io.stdout:write(s, "\n")
  io.stdout:flush()
end

-- big files, made of realistic code, in copies of the fixture projects ------------

local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end

local function go_file(path, units)
  local l = {
    "package main",
    "",
    "import (",
    '\t"context"',
    '\t"fmt"',
    '\t"log/slog"',
    '\t"strings"',
    ")",
    "",
    "// Store loads records by id.",
    "type Store interface {",
    "\tLoad(ctx context.Context, id string) (*Record, error)",
    "}",
    "",
    "// Record is what a handler serves.",
    "type Record struct {",
    "\tTags []string",
    "}",
  }
  for n = 1, units do
    vim.list_extend(l, {
      "",
      ("// Handler%d serves the %dth route. It validates the request, loads the"):format(n, n),
      "// record and writes the response.",
      ("type Handler%d struct {"):format(n),
      "\tstore Store",
      "\tlog   *slog.Logger",
      "}",
      "",
      ("func (h *Handler%d) Serve(ctx context.Context, id string) (*Record, error) {"):format(n),
      '\tif id == "" {',
      ('\t\treturn nil, fmt.Errorf("handler %d: empty id")'):format(n),
      "\t}",
      "\trec, err := h.store.Load(ctx, id)",
      "\tif err != nil {",
      ('\t\treturn nil, fmt.Errorf("handler %d: load %%s: %%w", id, err)'):format(n),
      "\t}",
      "\tfor i, tag := range rec.Tags {",
      '\t\tif strings.HasPrefix(tag, "x-") {',
      '\t\t\trec.Tags[i] = strings.TrimPrefix(tag, "x-")',
      "\t\t}",
      "\t}",
      '\th.log.Info("served", "id", id, "tags", len(rec.Tags))',
      "\treturn rec, nil",
      "}",
    })
  end
  write(path, l)
end

local function rust_file(path, units)
  local l = { "//! Handlers, generated for the benchmark." }
  for n = 1, units do
    vim.list_extend(l, {
      "",
      ("/// Handler %d: validates and loads a record."):format(n),
      ("pub struct Handler%d {"):format(n),
      "    prefix: String,",
      "}",
      "",
      ("impl Handler%d {"):format(n),
      "    pub fn serve(&self, id: &str) -> Result<Vec<String>, String> {",
      "        if id.is_empty() {",
      ('            return Err(format!("handler %d: empty id"));'):format(n),
      "        }",
      "        let tags: Vec<String> = id",
      "            .split(',')",
      "            .map(|t| t.trim_start_matches(self.prefix.as_str()).to_string())",
      "            .collect();",
      "        match tags.len() {",
      '            0 => Err("none".into()),',
      "            _ => Ok(tags),",
      "        }",
      "    }",
      "}",
    })
  end
  write(path, l)
end

local function tsx_file(path, units)
  local l = {}
  for n = 1, units do
    vim.list_extend(l, {
      ("export function Card%d({ title, items }: { title: string; items: string[] }) {"):format(n),
      "  const visible = items.filter((i) => i.length > 0);",
      "  return (",
      '    <section className="rounded-lg border border-gray-200 bg-white p-4 shadow-sm">',
      '      <h2 className="text-lg font-semibold tracking-tight text-gray-900">{title}</h2>',
      "      <ul>",
      "        {visible.map((item) => (",
      '          <li key={item} className="text-sm leading-6 text-gray-600">',
      "            {item}",
      "          </li>",
      "        ))}",
      "      </ul>",
      "    </section>",
      "  );",
      "}",
      "",
    })
  end
  write(path, l)
end

local files = given
if #files == 0 then
  go_file(work .. "/go/big.go", 160)
  rust_file(work .. "/rust/src/big.rs", 200)
  vim.fn.writefile({ "pub mod big;" }, work .. "/rust/src/lib.rs", "a")
  tsx_file(work .. "/ts/big.tsx", 150)
  files = { work .. "/go/big.go", work .. "/rust/src/big.rs", work .. "/ts/big.tsx" }
end

-- the editor under test ------------------------------------------------------------

vim.o.columns, vim.o.lines = 160, 50
local spawned = vim.uv.hrtime()
vim.fn.jobstart({
  "nvim",
  "--cmd",
  "luafile " .. here .. "/timers.lua",
  "--listen",
  sock,
  "--startuptime",
  work .. "/startup.log",
  files[1],
}, {
  term = true,
  cwd = vim.fs.dirname(files[1]),
  env = { XDG_STATE_HOME = work .. "/state", TERM = "xterm-256color", COLORTERM = "truecolor" },
})
if not vim.wait(30000, function()
  return vim.uv.fs_stat(sock) ~= nil
end, 20) then
  out("the editor never opened its socket")
  os.exit(1)
end
local ch = vim.fn.sockconnect("pipe", sock, { rpc = true })
local function lua(code, ...)
  return vim.rpcrequest(ch, "nvim_exec_lua", code, { ... })
end
local function sleep(ms)
  vim.wait(ms, function()
    return false
  end)
end

vim.wait(30000, function()
  return lua("return vim.v.vim_did_enter == 1 and package.loaded.lualine ~= nil")
end, 50)
local ready_ms = (vim.uv.hrtime() - spawned) / 1e6
lua("dofile(...)", here .. "/probe.lua")
-- BENCH_SETUP: Lua to run in the editor before measuring, to try a
-- setting without changing the config (an A/B)
if (vim.env.BENCH_SETUP or "") ~= "" then
  lua(vim.env.BENCH_SETUP)
  out("setup: " .. vim.env.BENCH_SETUP)
end
if #given > 0 then
  -- your own files: the config's autosave (lua/util/autosave.lua) would
  -- write the typing scenario's edits to them on leaving insert mode
  lua("pcall(vim.api.nvim_del_augroup_by_name, 'autosave')")
end

-- reporting ------------------------------------------------------------------------

local function stats(samples)
  table.sort(samples)
  local n = #samples
  if n == 0 then
    return "no samples"
  end
  local function at(p)
    return samples[math.max(1, math.ceil(n * p))]
  end
  return ("n=%3d  p50 %6.1f  p95 %6.1f  max %6.1f ms"):format(n, at(0.5), at(0.95), samples[n])
end

--- The first `n` lines of a profiler report that carry a share.
local function top(path, n)
  local report = vim.uv.fs_stat(path) and vim.fn.readfile(path) or {}
  local shown = 0
  for _, l in ipairs(report) do
    if l:match("%%") and shown < n then
      out("      " .. vim.trim(l))
      shown = shown + 1
    end
  end
end

local slow = {} -- the worst scenarios, for the summary
local function scenario(label, keys, pace, prof)
  lua("BENCH.wrap_autocmds(); BENCH.take_handlers(0); BENCH.reset(); BENCH.prof_start(...)", prof)
  for _, k in ipairs(keys) do
    vim.rpcnotify(ch, "nvim_exec_lua", "BENCH.press(...)", { k })
    sleep(pace)
  end
  vim.wait(10000, function()
    return lua("return BENCH.idle()")
  end, 50)
  local res = lua("BENCH.prof_stop(); return BENCH.take()")
  local function p95(t)
    table.sort(t)
    return t[math.max(1, math.ceil(#t * 0.95))] or 0
  end
  local split = ("  [p95: key %.1f, redraw %.1f]"):format(p95(res.handling), p95(res.drawing))
  local line = ("  %-22s %s%s%s"):format(
    label,
    stats(res.samples),
    split,
    res.missed > 0 and ("  (%d with no redraw)"):format(res.missed) or ""
  )
  out(line)
  table.sort(res.keys, function(a, b)
    return a[2] > b[2]
  end)
  local worst = {}
  for i = 1, math.min(3, #res.keys) do
    worst[i] = ("%s %.1f"):format(res.keys[i][1], res.keys[i][2])
  end
  out("      slowest keys: " .. table.concat(worst, ", "))
  for _, h in ipairs(lua("return BENCH.take_handlers(3)")) do
    out("      handler " .. h)
  end
  slow[#slow + 1] = { p95 = res.samples[math.max(1, math.ceil(#res.samples * 0.95))] or 0, line = line, prof = prof }
end

local function rep(key, n)
  local t = {}
  for i = 1, n do
    t[i] = key
  end
  return t
end
local function chars(s)
  local t = {}
  for c in s:gmatch(".") do
    t[#t + 1] = c == "<" and "<lt>" or c
  end
  return t
end
local function concat(...)
  local t = {}
  for _, l in ipairs({ ... }) do
    vim.list_extend(t, l)
  end
  return t
end

local typed = {
  go = "value := compute(1, 2)",
  rust = "let value = compute(1, 2);",
  typescriptreact = "const value = compute(1, 2);",
}

-- startup --------------------------------------------------------------------------

local lz = lua("return BENCH.lazy()")
local log = table.concat(vim.fn.readfile(work .. "/startup.log"), "\n")
local started = log:match("\n(%d+%.%d+)[^\n]*NVIM STARTED") or "?"
out(
  ("startup: %s ms to the first screen (--startuptime), %.1f ms to UIEnter (lazy), ready for input after %.0f ms"):format(
    started,
    lz.startuptime,
    ready_ms
  )
)
out(("plugins: %d loaded at startup of %d"):format(lz.loaded, lz.count))
for _, p in ipairs(lz.plugins) do
  out(("  %-34s %6.1f ms"):format(p[1], p[2]))
end

-- per file -------------------------------------------------------------------------

vim.fn.mkdir(work .. "/prof", "p")
for fi, file in ipairs(files) do
  local t0 = vim.uv.hrtime()
  if fi > 1 then
    lua("BENCH.open(...)", file, ("%s/prof/open-%s.txt"):format(work, vim.fs.basename(file)))
    vim.wait(10000, function()
      return lua("return BENCH.opened().drawn ~= nil")
    end, 10)
  end
  local opened = lua("return BENCH.opened()")
  vim.wait(60000, function()
    return #lua("return BENCH.servers()") > 0
  end, 50)
  local attach_ms = (vim.uv.hrtime() - (fi > 1 and t0 or spawned)) / 1e6
  local ft = lua("return vim.bo.filetype")
  local lines = lua("return vim.api.nvim_buf_line_count(0)")
  out("")
  out(
    ("%s  (%s, %d lines, servers: %s)"):format(
      vim.fs.basename(file),
      ft,
      lines,
      table.concat(lua("return BENCH.servers()"), ", ")
    )
  )
  if fi > 1 then
    out(
      ("  open: :edit %.1f ms, first redraw %.1f ms, language server attached after %.0f ms"):format(
        opened.cmd or -1,
        opened.drawn or -1,
        attach_ms
      )
    )
    top(("%s/prof/open-%s.txt"):format(work, vim.fs.basename(file)), 6)
    for _, q in ipairs(lua("return BENCH.take_queries()")) do
      out("    query " .. q)
    end
  else
    out(("  language server attached %.0f ms after the editor started"):format(attach_ms))
  end
  sleep(4000) -- let the server's first answers (folds, tokens, diagnostics) land
  out(
    ("  copilot attached: %s"):format(
      lua("return #vim.lsp.get_clients({ bufnr = 0, name = 'copilot' }) > 0") and "yes" or "NO"
    )
  )

  local name = vim.fs.basename(file):gsub("%W", "_")
  local function prof(s)
    return ("%s/prof/%s-%s.txt"):format(work, name, s)
  end
  lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  scenario("hold down, then up", concat(rep("k", 80), rep("j", 80)), 30, prof("jk"))
  scenario("half-page scrolls", concat(rep("<S-K>", 8), rep("<S-J>", 8)), 80, prof("scroll"))
  lua("vim.api.nvim_win_set_cursor(0, { 30, 0 })")
  scenario("word motions e, w", concat(rep("e", 40), rep("w", 40)), 40, prof("words"))
  lua("vim.api.nvim_win_set_cursor(0, { 30, 0 })")
  scenario(
    "typing in insert",
    -- the line typed three times over, for enough keys that the p95 holds still
    concat(
      { "o" },
      chars(typed[ft] or "value = compute(1, 2)"),
      { "<Esc>", "o" },
      chars(typed[ft] or "value = compute(1, 2)"),
      { "<Esc>", "o" },
      chars(typed[ft] or "value = compute(1, 2)"),
      { "<Esc>" }
    ),
    45,
    prof("insert")
  )
  lua("vim.cmd('silent! undo 0')") -- back to the file as it was
  lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  scenario(
    "search /, then n",
    concat({ "/" }, chars("return"), { "<CR>" }, rep("n", 10), { "<Esc>" }),
    60,
    prof("search")
  )
  lua("vim.cmd('normal! zM'); vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  scenario("hold down, folds closed", rep("k", 60), 30, prof("folds"))
  lua("vim.cmd('normal! zR')")
end

-- idle, handlers, errors ------------------------------------------------------------

out("")
local c0 = lua("return BENCH.cpu()")
sleep(10000)
local idle = (lua("return BENCH.cpu()") - c0) / 100 -- % of one core over 10 s
out(("idle: %.1f%% of a core over 10 s with nothing typed"):format(idle))
local h = lua("return BENCH.handles()")
out("  open timers, by the code that made them:")
for i, t in ipairs(h.timers) do
  if i <= 12 then
    out(("    %4d open, %d running  %s"):format(t.open, t.active, t.site))
    for _, r in ipairs(t["repeat"]) do
      out("           repeating every " .. r)
    end
  end
end
local kinds = {}
for k, n in pairs(h.kinds) do
  kinds[#kinds + 1] = k .. "=" .. n
end
table.sort(kinds)
out("  handles: " .. table.concat(kinds, " "))
out("handlers per event (each runs on every matching keystroke):")
local hs = lua("return BENCH.handlers()")
local evs = vim.tbl_keys(hs)
table.sort(evs, function(a, b)
  return hs[a] > hs[b]
end)
for _, e in ipairs(evs) do
  out(("  %-14s %d"):format(e, hs[e]))
end
local msgs = lua("return BENCH.messages()")
out("messages during the run: " .. (msgs == "" and "(none)" or ("\n" .. msgs)))

-- where the time went in the slowest scenarios
table.sort(slow, function(a, b)
  return a.p95 > b.p95
end)
out("")
out("hottest Lua in the three slowest scenarios (LuaJIT sampling profiler):")
for i = 1, math.min(3, #slow) do
  out(slow[i].line)
  local report = vim.uv.fs_stat(slow[i].prof) and vim.fn.readfile(slow[i].prof) or {}
  local shown = 0
  for _, l in ipairs(report) do
    if l:match("%%") and shown < 8 then
      out("      " .. vim.trim(l))
      shown = shown + 1
    end
  end
end
out("")
out("profiles: " .. work .. "/prof")

vim.rpcnotify(ch, "nvim_exec_lua", "vim.cmd('qa!')", {})
sleep(500)
os.exit(0)
