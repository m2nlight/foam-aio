-- Tags panel: a floating list of all tags found in the workspace. Frontmatter
-- `tags:` values and inline GitHub-style #tags are both indexed.

local index = require("foam-aio.index")
local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local namespace = vim.api.nvim_create_namespace("foam_aio_tags")
local state = { bufnr = nil, winid = nil, filter = "" }

local function note_tags(entry)
  local tags = {}
  local seen = {}
  local function add(tag)
    local key = tag:lower()
    if not seen[key] then
      seen[key] = true
      tags[#tags + 1] = tag
    end
  end
  for _, tag in ipairs(entry.tags or {}) do
    add(tag)
  end
  local fenced = false
  for _, line in ipairs(entry.lines or {}) do
    if line:match("^%s*```") then
      fenced = not fenced
    elseif not fenced and not line:match("^%s*#%s") then
      -- Ignore wiki links and inline code; only count #tags preceded by
      -- whitespace, as GitHub does.
      local clean = line:gsub("%[%[[^%]]*%]%]", ""):gsub("`[^`]*`", "")
      local pos = 1
      while true do
        local start = clean:find("#", pos, true)
        if not start then
          break
        end
        local previous = start > 1 and clean:sub(start - 1, start - 1) or " "
        local tag = clean:sub(start + 1):match("^([%a][%w_/-]*)")
        if tag and previous:match("%s") then
          add(tag)
        end
        pos = start + 1
      end
    end
  end
  return tags
end

function M.collect()
  local idx = index.build()
  local tags = {}
  local by_name = {}
  for _, entry in ipairs(idx.entries) do
    for _, tag in ipairs(note_tags(entry)) do
      local key = tag:lower()
      local item = by_name[key]
      if not item then
        item = { name = tag, count = 0, entries = {} }
        by_name[key] = item
        tags[#tags + 1] = item
      end
      item.count = item.count + 1
      item.entries[#item.entries + 1] = entry
    end
  end
  table.sort(tags, function(a, b)
    if a.count == b.count then
      return a.name:lower() < b.name:lower()
    end
    return a.count > b.count
  end)
  return tags
end

function M.entries_for(tag)
  local wanted = util.trim(tag or ""):gsub("^#", ""):lower()
  local items = {}
  for _, item in ipairs(M.collect()) do
    if item.name:lower() == wanted then
      for _, entry in ipairs(item.entries) do
        local lnum = 1
        for i, line in ipairs(entry.lines or {}) do
          if line:lower():find("#" .. wanted, 1, true) then
            lnum = i
            break
          end
        end
        items[#items + 1] = {
          filename = entry.path,
          lnum = lnum,
          col = 1,
          text = (entry.title or entry.stem) .. "  " .. entry.rel,
        }
      end
      break
    end
  end
  return items
end

function M.show(tag)
  local items = M.entries_for(tag)
  util.qf_list(items, "foam-aio tag: #" .. tostring(tag))
end

local function tag_under_cursor()
  local line = vim.api.nvim_get_current_line()
  return line:match("^#([%w_/-]+)")
end

function M.close()
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    vim.api.nvim_win_close(state.winid, true)
  end
  state.winid, state.bufnr = nil, nil
end

local function render()
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    return
  end
  index.invalidate()
  local all = M.collect()
  local needle = util.trim(state.filter):lower()
  local tags = {}
  for _, item in ipairs(all) do
    if needle == "" or item.name:lower():find(needle, 1, true) then
      tags[#tags + 1] = item
    end
  end

  local lines = {
    "Tags (" .. #tags .. ")" .. (needle ~= "" and ' filter: "' .. state.filter .. '"' or ""),
    "CR: notes  o: open first  f: filter  r: refresh  q: close",
    "────────────────────────────────────────",
  }
  for _, item in ipairs(tags) do
    lines[#lines + 1] = string.format("#%-36s (%d)", item.name, item.count)
  end
  if #tags == 0 then
    lines[#lines + 1] = "No tags found"
  end

  vim.bo[state.bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(state.bufnr, 0, -1, false, lines)
  vim.bo[state.bufnr].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.bufnr, namespace, 0, -1)
  vim.api.nvim_buf_add_highlight(state.bufnr, namespace, "Title", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(state.bufnr, namespace, "Comment", 1, 0, -1)
  for i = 3, #lines do
    local line = lines[i]
    if line:match("^#") then
      local count_start = line:find("%(%d+%)")
      vim.api.nvim_buf_add_highlight(state.bufnr, namespace, "Tag", i - 1, 0, count_start and count_start - 1 or -1)
      vim.api.nvim_buf_add_highlight(state.bufnr, namespace, "Number", i - 1, count_start and count_start - 1 or 0, -1)
    end
  end
end

function M.refresh()
  render()
end

function M.open(filter)
  M.close()
  state.filter = util.trim(filter or "")
  local bufnr = vim.api.nvim_create_buf(false, true)
  state.bufnr = bufnr
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].filetype = "foam-tags"
  vim.bo[bufnr].modifiable = false
  vim.api.nvim_buf_set_name(bufnr, "foam-aio-tags")

  local cfg = config.get().tags_panel or {}
  local width = math.min(tonumber(cfg.width) or 52, vim.o.columns - 4)
  local height = math.min(tonumber(cfg.height) or 18, vim.o.lines - 4)
  state.winid = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    width = math.max(width, 24),
    height = math.max(height, 6),
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " foam-aio tags ",
    title_pos = "center",
  })

  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = bufnr, silent = true, desc = "foam-aio tags: " .. desc })
  end
  map("q", M.close, "close")
  map("<Esc>", M.close, "close")
  map("r", M.refresh, "refresh")
  map("f", function()
    state.filter = vim.fn.input("Filter tags: ", state.filter)
    render()
  end, "filter")
  map("<CR>", function()
    local tag = tag_under_cursor()
    if tag then
      M.close()
      M.show(tag)
    end
  end, "show notes")
  map("o", function()
    local tag = tag_under_cursor()
    if not tag then
      return
    end
    local items = M.entries_for(tag)
    if items[1] then
      M.close()
      vim.cmd("edit " .. vim.fn.fnameescape(items[1].filename))
      vim.api.nvim_win_set_cursor(0, { items[1].lnum, 0 })
    else
      util.notify("No notes for #" .. tag, "INFO")
    end
  end, "open first note")

  render()
  return state.winid
end

return M
