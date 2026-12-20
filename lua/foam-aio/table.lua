local util = require("foam-aio.util")

local M = {}

local alignments = { left = true, center = true, right = true, none = true }
local alignment_order = { "left", "center", "right", "none" }

local function is_table_line(line)
  return line:match("^%s*|") ~= nil
end

-- Split a Markdown table row into cells, keeping the original whitespace so
-- that unrelated columns are left untouched by an edit.
local function parse_row(line)
  local indent = line:match("^%s*") or ""
  local pos = #indent + 1
  if line:sub(pos, pos) ~= "|" then
    return nil
  end

  local cells = {}
  pos = pos + 1
  local cell_start = pos
  local i = pos
  while i <= #line do
    local c = line:sub(i, i)
    if c == "\\" then
      i = i + 2 -- skip escaped characters (including \|)
    elseif c == "|" then
      cells[#cells + 1] = {
        text = line:sub(cell_start, i - 1),
        start = cell_start,
        finish = i,
      }
      cell_start = i + 1
      i = i + 1
    else
      i = i + 1
    end
  end

  local trailing = line:sub(cell_start)
  local closed = true
  if util.trim(trailing) ~= "" then
    cells[#cells + 1] = {
      text = trailing,
      start = cell_start,
      finish = #line,
    }
    trailing = ""
    closed = false
  end

  return { indent = indent, cells = cells, trailing = trailing, closed = closed }
end

local function render_row(row)
  local texts = {}
  for i, cell in ipairs(row.cells) do
    texts[i] = cell.text
  end
  local line = row.indent .. "|" .. table.concat(texts, "|")
  if row.closed then
    line = line .. "|"
  end
  return line .. row.trailing
end

local function cell_alignment(cell)
  local core = util.trim(cell.text)
  if not core:match("^:?%-+:?$") then
    return nil
  end
  local left = core:sub(1, 1) == ":"
  local right = core:sub(-1) == ":"
  if left and right then
    return "center"
  elseif left then
    return "left"
  elseif right then
    return "right"
  end
  return "none"
end

local function is_separator(parsed)
  if not parsed or #parsed.cells == 0 then
    return false
  end
  for _, cell in ipairs(parsed.cells) do
    if not cell_alignment(cell) then
      return false
    end
  end
  return true
end

local function alignment_marker(alignment, width)
  width = math.max(width or 3, 3)
  if alignment == "left" then
    return ":" .. string.rep("-", width - 1)
  elseif alignment == "right" then
    return string.rep("-", width - 1) .. ":"
  elseif alignment == "center" then
    return ":" .. string.rep("-", math.max(width - 2, 1)) .. ":"
  end
  return string.rep("-", width)
end

local function table_context()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, true)
  if not is_table_line(lines[lnum]) then
    return nil
  end

  local first, last = lnum, lnum
  while first > 1 and is_table_line(lines[first - 1]) do
    first = first - 1
  end
  while last < #lines and is_table_line(lines[last + 1]) do
    last = last + 1
  end

  local rows, separator = {}, nil
  for i = first, last do
    local parsed = parse_row(lines[i])
    if not parsed then
      return nil
    end
    rows[#rows + 1] = { parsed = parsed }
    if not separator and is_separator(parsed) then
      separator = #rows
    end
  end
  if not separator then
    return nil
  end

  return {
    rows = rows,
    separator = separator,
    current = lnum - first + 1,
    first = first,
    last = last,
  }
end

local function context_or_notify()
  local ctx = table_context()
  if not ctx then
    util.notify("Cursor is not inside a Markdown table with a separator row", "WARN")
    return nil
  end
  return ctx
end

local function column_at(ctx)
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local best, distance = 1, nil
  local row = ctx.rows[ctx.current]
  for index, cell in ipairs(row.parsed.cells) do
    local d
    if col >= cell.start and col <= cell.finish then
      d = 0
    elseif col < cell.start then
      d = cell.start - col
    else
      d = col - cell.finish
    end
    if not distance or d < distance then
      best, distance = index, d
    end
  end
  return best
end

local function column_width(ctx, column)
  local width = 3
  for index, row in ipairs(ctx.rows) do
    if index ~= ctx.separator then
      local cell = row.parsed.cells[column]
      if cell then
        width = math.max(width, #util.trim(cell.text))
      end
    end
  end
  return width
end

local function cell_start_col(parsed, column)
  local pos = #parsed.indent + 2
  for i = 1, column - 1 do
    pos = pos + #parsed.cells[i].text + 1
  end
  return pos
end

local function apply_alignment(ctx, column, alignment)
  local cell = ctx.rows[ctx.separator].parsed.cells[column]
  if not cell then
    return
  end
  local leading, core, trailing = cell.text:match("^(%s*)(.-)(%s*)$")
  local width = math.max(#util.trim(core), 3)
  cell.text = (leading or "") .. alignment_marker(alignment, width) .. (trailing or " ")
end

local function write_rows(ctx)
  local rendered = {}
  for _, row in ipairs(ctx.rows) do
    rendered[#rendered + 1] = render_row(row.parsed)
  end
  vim.api.nvim_buf_set_lines(0, ctx.first - 1, ctx.last, false, rendered)
end

function M.insert_column()
  local ctx = context_or_notify()
  if not ctx then
    return
  end

  local index = column_at(ctx)
  local at = math.min(index + 1, #ctx.rows[ctx.separator].parsed.cells + 1)
  local width = column_width(ctx, index)
  for i, row in ipairs(ctx.rows) do
    local text
    if i == ctx.separator then
      text = " " .. alignment_marker("none", width) .. " "
    else
      text = " " .. string.rep(" ", width) .. " "
    end
    table.insert(row.parsed.cells, at, { text = text })
  end

  write_rows(ctx)
  local parsed = ctx.rows[ctx.current].parsed
  local col = cell_start_col(parsed, at)
  pcall(vim.api.nvim_win_set_cursor, 0, { vim.api.nvim_win_get_cursor(0)[1], col })
  util.notify("Column inserted", "INFO")
end

function M.delete_column()
  local ctx = context_or_notify()
  if not ctx then
    return
  end

  local index = column_at(ctx)
  if #ctx.rows[ctx.separator].parsed.cells <= 1 then
    util.notify("Cannot delete the only column", "WARN")
    return
  end

  for _, row in ipairs(ctx.rows) do
    table.remove(row.parsed.cells, index)
  end
  write_rows(ctx)

  local parsed = ctx.rows[ctx.current].parsed
  local col = cell_start_col(parsed, math.min(index, #parsed.cells))
  pcall(vim.api.nvim_win_set_cursor, 0, { vim.api.nvim_win_get_cursor(0)[1], col })
  util.notify("Column deleted", "INFO")
end

function M.insert_row()
  local ctx = context_or_notify()
  if not ctx then
    return
  end

  local at
  if ctx.current < ctx.separator then
    at = ctx.separator + 1 -- inserting after the header stays before the separator
  else
    at = ctx.current + 1
  end

  local separator = ctx.rows[ctx.separator].parsed
  local cells = {}
  for column = 1, #separator.cells do
    cells[column] = { text = " " .. string.rep(" ", column_width(ctx, column)) .. " " }
  end
  table.insert(ctx.rows, at, {
    parsed = {
      indent = separator.indent,
      cells = cells,
      trailing = separator.trailing,
      closed = separator.closed,
    },
  })

  write_rows(ctx)
  pcall(vim.api.nvim_win_set_cursor, 0, {
    ctx.first + at - 1,
    #separator.indent + 2,
  })
  util.notify("Row inserted", "INFO")
end

function M.delete_row()
  local ctx = context_or_notify()
  if not ctx then
    return
  end

  if ctx.current == ctx.separator then
    util.notify("Cannot delete the separator row", "WARN")
    return
  end
  if ctx.current == ctx.separator - 1 and #ctx.rows <= ctx.separator then
    util.notify("Cannot delete the only header row", "WARN")
    return
  end

  local was_header = ctx.current == ctx.separator - 1
  table.remove(ctx.rows, ctx.current)
  if was_header then
    -- Promote the first data row so the separator stays below a header.
    local header, data = ctx.rows[ctx.current], ctx.rows[ctx.current + 1]
    if data then
      ctx.rows[ctx.current], ctx.rows[ctx.current + 1] = data, header
    end
  end

  write_rows(ctx)
  pcall(vim.api.nvim_win_set_cursor, 0, {
    math.min(ctx.current, #ctx.rows) + ctx.first - 1,
    vim.api.nvim_win_get_cursor(0)[2],
  })
  util.notify("Row deleted", "INFO")
end

function M.complete_alignment()
  local values = vim.deepcopy(alignment_order)
  values[#values + 1] = "all"
  return values
end

function M.set_alignment(arg)
  local ctx = context_or_notify()
  if not ctx then
    return
  end

  local column = column_at(ctx)
  local all, alignment = false, nil
  for word in tostring(arg or ""):gmatch("%S+") do
    word = word:lower()
    if word == "all" then
      all = true
    elseif alignments[word] then
      alignment = word
    else
      util.notify("Unknown alignment: " .. word, "WARN")
      return
    end
  end

  local function apply(value)
    if all then
      for i = 1, #ctx.rows[ctx.separator].parsed.cells do
        apply_alignment(ctx, i, value)
      end
    else
      apply_alignment(ctx, column, value)
    end
    write_rows(ctx)
    util.notify("Alignment set to " .. value, "INFO")
  end

  if alignment then
    apply(alignment)
  else
    vim.ui.select(alignment_order, { prompt = "Foam table alignment" }, function(value)
      if value then
        apply(value)
      end
    end)
  end
end

return M
