-- Local implementations of the tools usually provided by fd/rg/fzf. They run
-- on the in-memory index and are fast enough for typical note collections, so
-- no external binary or network download is needed by default.

local util = require("foam-aio.util")
local index = require("foam-aio.index")

local M = {}

local function within(path, root)
  if not root then
    return true
  end
  local p = util.normalize(path):gsub("/+$", ""):lower()
  local r = util.normalize(root):gsub("/+$", ""):lower()
  return p:sub(1, #r + 1) == r .. "/"
end

function M.list_files(root)
  local idx = index.build()
  local paths = {}
  for _, entry in ipairs(idx.entries) do
    if within(entry.path, root) then
      paths[#paths + 1] = entry.path
    end
  end
  return paths
end

function M.search_files(query, root)
  local terms = {}
  for word in util.trim(query):lower():gmatch("%S+") do
    terms[#terms + 1] = word
  end
  if #terms == 0 then
    return {}
  end

  local idx = index.build()
  local paths = {}
  for _, entry in ipairs(idx.entries) do
    if within(entry.path, root) then
      local parts = { (entry.title or entry.stem):lower() }
      for _, line in ipairs(entry.lines or {}) do
        parts[#parts + 1] = line:lower()
      end
      local haystack = table.concat(parts, "\n")
      local matched = true
      for _, term in ipairs(terms) do
        if not haystack:find(term, 1, true) then
          matched = false
          break
        end
      end
      if matched then
        paths[#paths + 1] = entry.path
      end
    end
  end
  return paths
end

local function score(text, needle)
  text, needle = text:lower(), needle:lower()
  if needle == "" then
    return 1
  end
  local exact = text:find(needle, 1, true)
  if exact then
    return 1000 - exact + (#needle * 2)
  end
  local position, gaps, streak, first = 1, 0, 0, nil
  for i = 1, #needle do
    local found = text:find(needle:sub(i, i), position, true)
    if not found then
      return nil
    end
    if not first then
      first = found
    end
    gaps = gaps + (found - position)
    if i > 1 and found == position then
      streak = streak + 1
    end
    position = found + 1
  end
  return 100 - gaps + (streak * 5) - first
end

function M.rank(query, lines)
  local needle = util.trim(query)
  if needle == "" then
    return lines
  end
  local scored = {}
  for index_value, line in ipairs(lines) do
    local title = line:match("^(.-)\t") or line
    local value = score(title, needle)
    if value then
      scored[#scored + 1] = { line = line, value = value, order = index_value }
    end
  end
  table.sort(scored, function(a, b)
    if a.value == b.value then
      return a.order < b.order
    end
    return a.value > b.value
  end)
  local out = {}
  for _, item in ipairs(scored) do
    out[#out + 1] = item.line
  end
  return out
end

-- Native floating picker with incremental filtering. `callback` receives the
-- selected display line; callers can parse the path out of it.
function M.pick(lines, prompt, callback, initial_query)
  if #lines == 0 then
    return false
  end

  local bufnr = vim.api.nvim_create_buf(false, true)
  local group = vim.api.nvim_create_augroup("FoamLocalPicker" .. bufnr, { clear = true })
  local width = math.min(100, vim.o.columns - 4)
  local height = math.min(20, vim.o.lines - 4)
  local winid = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    width = math.max(width, 30),
    height = math.max(height, 6),
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " " .. (prompt or "foam-aio") .. " ",
    title_pos = "center",
  })

  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].filetype = "foam-picker"
  local namespace = vim.api.nvim_create_namespace("foam_aio_picker")
  local results = lines
  local query = util.trim(initial_query or "")

  local function close()
    vim.api.nvim_del_augroup_by_id(group)
    if vim.api.nvim_win_is_valid(winid) then
      vim.api.nvim_win_close(winid, true)
    end
  end

  local function render()
    results = M.rank(query, lines)
    local display = { (prompt or "Foam") .. "> " .. query }
    for _, line in ipairs(results) do
      display[#display + 1] = line
    end
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, display)
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    vim.api.nvim_buf_add_highlight(bufnr, namespace, "Question", 0, 0, -1)
    for i = 2, #display do
      vim.api.nvim_buf_add_highlight(bufnr, namespace, "Directory", i - 1, 0, display[i]:find("\t") or 0)
    end
    vim.api.nvim_win_set_cursor(winid, { 1, #display[1] })
  end

  local function choose()
    local row = vim.api.nvim_win_get_cursor(winid)[1]
    local selected = results[math.max(1, row - 1)]
    close()
    callback(selected)
  end

  vim.keymap.set("i", "<CR>", choose, { buffer = bufnr, silent = true })
  vim.keymap.set("n", "<CR>", choose, { buffer = bufnr, silent = true })
  vim.keymap.set({ "i", "n" }, "<Esc>", close, { buffer = bufnr, silent = true })
  vim.keymap.set("n", "q", close, { buffer = bufnr, silent = true })
  vim.keymap.set("i", "<C-n>", function()
    vim.api.nvim_win_set_cursor(winid, { math.min(#results + 1, vim.api.nvim_win_get_cursor(winid)[1] + 1), 0 })
  end, { buffer = bufnr, silent = true })
  vim.keymap.set("i", "<C-p>", function()
    vim.api.nvim_win_set_cursor(winid, { math.max(2, vim.api.nvim_win_get_cursor(winid)[1] - 1), 0 })
  end, { buffer = bufnr, silent = true })

  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    buffer = bufnr,
    callback = function()
      local first = vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] or ""
      local prefix = (prompt or "Foam") .. "> "
      query = first:sub(1, #prefix) == prefix and first:sub(#prefix + 1) or first
      render()
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = bufnr,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })

  render()
  vim.cmd("startinsert!")
  return true
end

return M
