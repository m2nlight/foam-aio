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

local function is_fence(line)
  return line:match("^%s*(```+)") ~= nil or line:match("^%s*(~~~+)") ~= nil
end

function M.format_lines(lines)
  local opts = config.get().format or {}
  local max_blank = tonumber(opts.max_blank_lines) or 2
  local out = {}
  local fenced = false
  local blanks = 0

  for _, original in ipairs(lines or {}) do
    local fence_line = is_fence(original)
    if fence_line then
      fenced = not fenced
    end

    if fenced or fence_line then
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
        line = normalize_table(line)
      end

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
  end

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
