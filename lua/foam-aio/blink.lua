local completion = require("foam-aio.completion")

local M = {}

function M.new(opts)
  completion.mark_external_source()
  return setmetatable({ opts = opts or {} }, { __index = M })
end

function M:enabled()
  return vim.bo.filetype == "markdown"
end

function M:get_trigger_characters()
  return { "[", "/", "=", "<", "`", "|", "$", "#", "-" }
end

function M:get_completions(ctx, callback)
  local bufnr = ctx and ctx.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    bufnr = vim.api.nvim_get_current_buf()
  end

  local row, col
  if ctx and type(ctx.cursor) == "table" then
    row = ctx.cursor[1] or 0
    col = ctx.cursor[2] or 0
  else
    local cursor = vim.api.nvim_win_get_cursor(0)
    row, col = cursor[1] - 1, cursor[2]
  end

  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local info = completion.context(line:sub(1, col))
  local items = {}
  for _, item in ipairs(info.items) do
    local entry = vim.deepcopy(item)
    entry.textEdit = {
      newText = item.insertText or item.label,
      range = {
        start = { line = row, character = info.start - 1 },
        ["end"] = { line = row, character = col },
      },
    }
    items[#items + 1] = entry
  end

  callback({
    items = items,
    is_incomplete_backward = false,
    is_incomplete_forward = false,
  })
end

return M
