-- Loaded with --cmd, before the config (tests/bench/driver.lua): records
-- where each libuv timer is made and which ones are started to repeat, so
-- the report can say who keeps timers open or wakes the editor while idle.
local uv = vim.uv
local sites = setmetatable({}, { __mode = "k" }) -- timer -> file:line that made it
local repeats = setmetatable({}, { __mode = "k" }) -- timer -> file:line that started it repeating
_G.BENCH_TIMERS = { sites = sites, repeats = repeats }

--- The first caller outside Neovim's own wrappers (vim.defer_fn and the like).
local function caller()
  for level = 3, 10 do
    local info = debug.getinfo(level, "Sl")
    if not info then
      return "?"
    end
    local src = info.short_src
    if not src:find("vim/_editor.lua", 1, true) and not src:find("vim/shared.lua", 1, true) and src ~= "[C]" then
      return (src:gsub("^.*/lazy/", ""):gsub("^.*/nvim/lua/", "")) .. ":" .. info.currentline
    end
  end
  return "?"
end

local new_timer = uv.new_timer
uv.new_timer = function(...)
  local t = new_timer(...)
  if t then
    sites[t] = caller()
  end
  return t
end

-- every timer shares one metatable: wrap its start to see repeating ones
local probe = new_timer()
local methods = getmetatable(probe).__index
probe:close()
local start = methods.start
methods.start = function(self, timeout, rep, cb)
  if type(rep) == "number" and rep > 0 then
    repeats[self] = caller()
  end
  return start(self, timeout, rep, cb)
end
