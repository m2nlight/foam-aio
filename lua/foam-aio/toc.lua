local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local updating = {}

local function is_markdown_buffer(bufnr)
  local cfg = config.get()
  if vim.bo[bufnr].filetype == "markdown" then
    return true
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  return name ~= "" and util.has_ext(name, cfg.notes_extensions)
end

local function frontmatter_end(lines)
  if lines[1] ~= "---" then
    return 0
  end
  for i = 2, #lines do
    if lines[i]:match("^%-%-%-%s*$") then
      return i
    end
  end
  return 0
end

local function fence_marker(line)
  local marker = line:match("^%s*(`+)") or line:match("^%s*(~+)")
  if marker and #marker >= 3 then
    return marker:sub(1, 1), #marker
  end
  return nil
end

local function is_fence_close(line, char, len)
  local marker = line:match("^%s*(" .. util.escape(char) .. "+)%s*$")
  return marker ~= nil and #marker >= len
end

local function heading_from_line(line)
  local hashes, text = line:match("^%s*(#+)%s+(.-)%s*$")
  if not hashes or #hashes > 6 then
    return nil
  end
  text = text:gsub("%s+#+%s*$", "")
  text = util.trim(text)
  if text == "" then
    return nil
  end
  return #hashes, text
end

-- Collect ATX headings outside fenced code blocks and frontmatter.
function M.headings(lines, min_level, max_level)
  local cfg = config.get()
  min_level = tonumber(min_level or cfg.toc_min_level) or 1
  max_level = tonumber(max_level or cfg.toc_max_level) or 6
  lines = lines or {}
  local headings = {}
  local start = frontmatter_end(lines) + 1
  local fence_char, fence_len = nil, 0
  local counts, seen = {}, {}

  for i = start, #lines do
    local line = lines[i]
    if fence_char then
      if is_fence_close(line, fence_char, fence_len) then
        fence_char, fence_len = nil, 0
      end
    else
      local char, len = fence_marker(line)
      if char then
        fence_char, fence_len = char, len
      else
        local level, text = heading_from_line(line)
        if level and level >= min_level and level <= max_level then
          local base = util.heading_slug(text)
          if base == "" then
            base = "section"
          end
          local slug = base
          if seen[slug] then
            local n = (counts[base] or 1)
            repeat
              slug = base .. "-" .. n
              n = n + 1
            until not seen[slug]
            counts[base] = n
          else
            counts[base] = 1
          end
          seen[slug] = true
          headings[#headings + 1] = {
            level = level,
            text = text,
            slug = slug,
            line = i,
          }
        end
      end
    end
  end
  return headings
end

local function escape_link_text(text)
  return (text:gsub("\\", "\\\\"):gsub("%[", "\\["):gsub("%]", "\\]"))
end

function M.build_lines(headings)
  if not headings or #headings == 0 then
    return {}
  end
  local base_level = headings[1].level
  for _, heading in ipairs(headings) do
    if heading.level < base_level then
      base_level = heading.level
    end
  end

  local out = {}
  for _, heading in ipairs(headings) do
    local depth = math.max(0, heading.level - base_level)
    out[#out + 1] = string.rep("  ", depth)
      .. "- [" .. escape_link_text(heading.text) .. "](#" .. heading.slug .. ")"
  end
  return out
end

local function is_toc_line(line)
  return line:match("^%s*[-*+]%s+%[.-%]%(#[^%)]*%)%s*$") ~= nil
end

-- Locate generated/recognisable TOC list blocks. A block is a contiguous run
-- of Markdown list items whose text links to an in-document `#anchor`.
function M.toc_blocks(lines)
  local blocks = {}
  local i = 1
  while i <= #lines do
    if is_toc_line(lines[i]) then
      local start = i
      while i + 1 <= #lines and is_toc_line(lines[i + 1]) do
        i = i + 1
      end
      blocks[#blocks + 1] = { start = start, finish = i }
    end
    i = i + 1
  end
  return blocks
end

local function same_lines(a, b)
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    if a[i] ~= b[i] then
      return false
    end
  end
  return true
end

local function adjust_row(row, blocks, new_count)
  for _, block in ipairs(blocks) do
    local old_count = block.finish - block.start + 1
    if row > block.finish then
      row = row + (new_count - old_count)
    elseif row >= block.start then
      row = block.start + math.min(row - block.start, math.max(0, new_count - 1))
    end
  end
  return math.max(1, row)
end

local function apply_updates(bufnr, lines, blocks, new_toc, opts)
  opts = opts or {}
  local current = vim.api.nvim_get_current_buf() == bufnr
  local view = current and vim.fn.winsaveview() or nil
  updating[bufnr] = true
  if opts.undojoin ~= false then
    pcall(vim.cmd, "silent! undojoin")
  end
  for i = #blocks, 1, -1 do
    local block = blocks[i]
    vim.api.nvim_buf_set_lines(bufnr, block.start - 1, block.finish, false, new_toc)
  end
  updating[bufnr] = nil
  if view then
    view.lnum = adjust_row(view.lnum, blocks, #new_toc)
    view.topline = adjust_row(view.topline, blocks, #new_toc)
    vim.fn.winrestview(view)
  end
  return not same_lines(lines, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
end

-- Regenerate every TOC block in the buffer from its current headings.
function M.update_buffer(bufnr, opts)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr)
    or vim.bo[bufnr].buftype ~= ""
    or updating[bufnr]
    or not is_markdown_buffer(bufnr) then
    return false
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local blocks = M.toc_blocks(lines)
  if #blocks == 0 then
    return false
  end

  local new_toc = M.build_lines(M.headings(lines))
  local changed = false
  for _, block in ipairs(blocks) do
    local existing = {}
    for i = block.start, block.finish do
      existing[#existing + 1] = lines[i]
    end
    if not same_lines(existing, new_toc) then
      changed = true
      break
    end
  end
  if not changed then
    return false
  end
  return apply_updates(bufnr, lines, blocks, new_toc, opts)
end

-- Insert a TOC at the cursor, or refresh an existing TOC under the cursor.
function M.generate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr)
    or vim.bo[bufnr].buftype ~= ""
    or not is_markdown_buffer(bufnr) then
    return false
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row = cursor[1]
  local blocks = M.toc_blocks(lines)
  for _, block in ipairs(blocks) do
    if row >= block.start and row <= block.finish then
      return M.update_buffer(bufnr, { undojoin = false })
    end
  end

  local headings = M.headings(lines)
  if #headings == 0 then
    util.notify("No headings found", "WARN")
    return false
  end
  local toc_lines = M.build_lines(headings)

  local before, after = {}, {}
  for i = 1, row - 1 do
    before[#before + 1] = lines[i]
  end
  local current_line = lines[row] or ""
  if current_line:match("^%s*$") then
    for i = row + 1, #lines do
      after[#after + 1] = lines[i]
    end
  else
    for i = row, #lines do
      after[#after + 1] = lines[i]
    end
  end

  local out = {}
  for _, line in ipairs(before) do
    out[#out + 1] = line
  end
  if #out > 0 and not out[#out]:match("^%s*$") then
    out[#out + 1] = ""
  end
  local toc_start = #out + 1
  for _, line in ipairs(toc_lines) do
    out[#out + 1] = line
  end
  if #after > 0 and not after[1]:match("^%s*$") then
    out[#out + 1] = ""
  end
  for _, line in ipairs(after) do
    out[#out + 1] = line
  end

  updating[bufnr] = true
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, out)
  updating[bufnr] = nil
  if vim.api.nvim_get_current_buf() == bufnr then
    pcall(vim.api.nvim_win_set_cursor, 0, { toc_start, 0 })
  end
  return true
end

return M
