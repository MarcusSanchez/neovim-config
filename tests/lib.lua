-- Shared scaffolding for the suites: a result log, PASS/FAIL checks and
-- waits (`open`), and for the server-backed suites a body that runs once
-- the named language server is attached (`suite`).
local M = {}

---@class tests.Helpers
---@field log fun(s: string)
---@field check fun(name: string, got: any, want: any)
---@field wait fun(ms: integer)

--- The result log at `path` ("w" unless `mode` says "a": a second pass
--- appends) and the checks that write to it.
---@return tests.Helpers
function M.open(path, mode)
  local logf = assert(io.open(path, mode or "w"))
  local t = {} ---@type tests.Helpers
  function t.log(s)
    logf:write(s, "\n")
    logf:flush()
  end
  function t.check(name, got, want)
    t.log(("%s %s: %s (want %s)"):format(got == want and "PASS" or "FAIL", name, tostring(got), tostring(want)))
  end
  function t.wait(ms)
    vim.wait(ms, function()
      return false
    end)
  end
  return t
end

---@param server string the language server to wait for
---@param body fun(t: tests.Helpers)
---@param opts? { timeout?: integer, deadline?: integer }
--- timeout: ms to wait for the server to attach (30000); deadline: ms for
--- the whole suite (120000), what actually bounds it
function M.suite(server, body, opts)
  opts = opts or {}
  local t = M.open(vim.fn.expand("%:p:h") .. "/result.log")
  vim.defer_fn(function()
    t.log("TIMEOUT")
    vim.cmd("qall!")
  end, opts.deadline or 120000)
  vim.schedule(function()
    local ok, err = pcall(function()
      vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
      vim.o.lines, vim.o.columns = 40, 120
      local attached = vim.wait(opts.timeout or 30000, function()
        return #vim.lsp.get_clients({ bufnr = 0, name = server }) > 0
      end, 100)
      t.check(server .. " attached", attached, true)
      body(t)
    end)
    t.log(ok and "DONE" or ("ERROR: " .. tostring(err)))
    vim.cmd("qall!")
  end)
end

return M
