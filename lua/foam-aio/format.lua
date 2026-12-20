-- Minimal Markdown formatter. It runs on the in-memory buffer, so no external
-- tool is needed and all rules can be switched off individually.

local config = require("foam-aio.config")

local M = {}

local function trim_trailing(line, preserve_hard_breaks)
  local stripped = line:gsub("%s+$", "")
  if preserve_hard_breaks and line ~= stripped then
    local spaces = line:match("( +)$")
    if spaces and #spaces >= 2 then
      return stripped .. "  " -- Markdown hard line break
    end
  end
  return stripped
end

local function trim(value)
  return tostring(value or ""):match("^%s*(.-)%s*$")
end

local function normalize_heading(line)
  local hashes, _, rest = line:match("^(#+)(%s+)(.-)%s*$")
  if hashes then
    return hashes .. " " .. trim(rest)
  end
  local hashes2, char, tail = line:match("^(#+)([^%s%w#])(.*)$")
  if hashes2 then
    return hashes2 .. " " .. char .. tail
  end
  -- "#Title here" is a heading missing its space; keep bare "#tag" untouched.
  local hashes3, words = line:match("^(#+)(%S+.*)$")
  if hashes3 and words:match("%s") then
    return hashes3 .. " " .. trim(words)
  end
  return line
end

local function normalize_table(line)
  local text = line:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" or not text:find("|", 1, true) then
    return line
  end
  if not text:match("^|") then
    text = "| " .. text
  end
  if not text:match("|%s*$") then
    text = text .. " |"
  end
  return text
end

-- Split a table row into cells, honoring escaped pipes (`\|`). Assumes the
-- row starts (after any indent) with `|`. Returns a list of raw cell strings,
-- or nil when the line is not a table row.
local function split_cells(line)
  local indent = line:match("^%s*") or ""
  local pos = #indent + 1
  if line:sub(pos, pos) ~= "|" then
    return nil
  end
  local cells = {}
  local buf = {}
  pos = pos + 1
  while pos <= #line do
    local c = line:sub(pos, pos)
    if c == "\\" and pos < #line then
      buf[#buf + 1] = line:sub(pos, pos + 1)
      pos = pos + 2
    elseif c == "|" then
      cells[#cells + 1] = table.concat(buf)
      buf = {}
      pos = pos + 1
    else
      buf[#buf + 1] = c
      pos = pos + 1
    end
  end
  if trim(table.concat(buf)) ~= "" then
    cells[#cells + 1] = table.concat(buf)
  end
  return cells
end

-- Return the alignment ("left"/"center"/"right"/"none") encoded by a separator
-- cell such as `:---:`, or nil when the cell is not a separator marker.
local function cell_alignment(text)
  local core = trim(text)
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

local function is_separator(cells)
  if #cells == 0 then
    return false
  end
  for _, cell in ipairs(cells) do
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

local function display_width(s)
  return vim.fn.strdisplaywidth(tostring(s or ""))
end

local function pad_to(text, target)
  local pad = target - display_width(text)
  if pad <= 0 then
    return text
  end
  return text .. string.rep(" ", pad)
end

-- Align the columns of a table block: pad short cells and shrink overly wide
-- cells so every pipe lines up. Blocks without a separator row are only given
-- leading/trailing pipes.
local function format_table_block(block)
  local rows = {}
  for _, line in ipairs(block) do
    local cells = split_cells(line)
    if cells then
      rows[#rows + 1] = cells
    end
  end

  local sep
  for i, cells in ipairs(rows) do
    if is_separator(cells) then
      sep = i
      break
    end
  end
  if not sep then
    local out = {}
    for _, line in ipairs(block) do
      out[#out + 1] = normalize_table(line)
    end
    return out
  end

  local cols = #rows[sep]
  for _, cells in ipairs(rows) do
    cols = math.max(cols, #cells)
  end

  local align = {}
  for c = 1, cols do
    align[c] = cell_alignment(rows[sep][c] or "")
  end

  local widths = {}
  for c = 1, cols do
    widths[c] = 3
    if align[c] == "left" or align[c] == "right" then
      widths[c] = math.max(widths[c], 4)
    elseif align[c] == "center" then
      widths[c] = math.max(widths[c], 5)
    end
  end
  for i, cells in ipairs(rows) do
    if i ~= sep then
      for c = 1, cols do
        widths[c] = math.max(widths[c], display_width(trim(cells[c] or "")))
      end
    end
  end

  local out = {}
  for i, cells in ipairs(rows) do
    local parts = {}
    for c = 1, cols do
      local text
      if i == sep then
        text = alignment_marker(align[c], widths[c])
      else
        text = trim(cells[c] or "")
      end
      parts[c] = " " .. pad_to(text, widths[c]) .. " "
    end
    out[#out + 1] = "|" .. table.concat(parts, "|") .. "|"
  end
  return out
end

local function is_fence(line)
  return line:match("^%s*(```+)") ~= nil or line:match("^%s*(~~~+)") ~= nil
end

function M.format_lines(lines)
  local opts = config.get().format or {}
  local max_blank = tonumber(opts.max_blank_lines) or 2
  local out = {}
  local fenced = false
  local blanks = 0
  local pending = {}

  local function flush_pending()
    if #pending > 0 then
      for _, l in ipairs(format_table_block(pending)) do
        out[#out + 1] = l
      end
      pending = {}
    end
  end

  local function emit(line)
    if line:match("^%s*$") then
      blanks = blanks + 1
      if blanks <= max_blank then
        out[#out + 1] = ""
      end
    else
      blanks = 0
      out[#out + 1] = line
    end
  end

  for _, original in ipairs(lines or {}) do
    local fence_line = is_fence(original)
    if fence_line then
      fenced = not fenced
    end

    if fenced or fence_line then
      flush_pending()
      out[#out + 1] = original
      blanks = 0
    else
      local line = original
      if opts.trim_trailing_whitespace ~= false then
        local heading = line:match("^%s*#") ~= nil
        line = trim_trailing(line, opts.preserve_hard_breaks ~= false and not heading)
      end
      if opts.normalize_headings ~= false then
        line = normalize_heading(line)
      end

      if opts.normalize_table_pipes then
        if line:match("^%s*|") then
          pending[#pending + 1] = line
          blanks = 0
        else
          flush_pending()
          emit(normalize_table(line))
        end
      else
        emit(line)
      end
    end
  end
  flush_pending()

  if opts.ensure_final_newline ~= false and out[#out] ~= "" then
    out[#out + 1] = ""
  end
  return out
end

function M.format_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local formatted = M.format_lines(lines)
  if table.concat(lines, "\n") == table.concat(formatted, "\n") then
    return false
  end

  local view = vim.fn.winsaveview()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, formatted)
  if vim.api.nvim_get_current_buf() == bufnr then
    vim.fn.winrestview(view)
  end
  return true
end

return M
