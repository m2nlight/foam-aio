local index = require("foam-aio.index")

local M = {}

-- Dedicated diagnostic namespace so foam-aio diagnostics can be toggled and
-- filtered independently of other LSP servers.
M.namespace = vim.api.nvim_create_namespace("foam_aio")

-- Publish unresolved-link diagnostics for a single buffer. These surface in
-- the same places as LSP diagnostics (virtual text, signs, `vim.diagnostic`).
function M.publish(bufnr)
  bufnr = bufnr or 0
  local idx = index.build()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return
  end

  local path_key = index.key(path)
  local diags = {}

  for _, problem in ipairs(idx.unresolved) do
    if index.key(problem.source.path) == path_key then
      local message = problem.kind == "definition"
        and ("Missing link target: " .. problem.raw)
        or ("Unresolved wiki link: " .. problem.raw)
      local line = problem.text or ""
      table.insert(diags, {
        lnum = problem.lnum - 1,
        col = 0,
        end_lnum = problem.lnum - 1,
        end_col = #line,
        severity = vim.diagnostic.severity.WARN,
        source = "foam-aio",
        message = message,
      })
    end
  end

  vim.diagnostic.set(M.namespace, bufnr, diags)
end

-- Remove Foam diagnostics from a buffer.
function M.clear(bufnr)
  vim.diagnostic.set(M.namespace, bufnr or 0, {})
end

return M
