-- Markdown editing helpers inspired by popular Neovim Markdown plugins:
-- smart list/task continuation on <CR>, task checkbox toggling and inline
-- formatting toggles. Automatic keymaps are skipped when a known conflicting
-- plugin or an existing mapping is detected.

local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local fence_close_patterns = {
  ["`"] = "^%s*`+%s*$",
  ["~"] = "^%s*~+%s*$",
}

local function module_present(name)
  if package.loaded[name] ~= nil then
    return true
  end
  local modpath = name:gsub("%.", "/")
  if #vim.api.nvim_get_runtime_file("lua/" .. modpath .. "/init.lua", false) > 0 then
    return true
  end
  return #vim.api.nvim_get_runtime_file("lua/" .. modpath .. ".lua", false) > 0
end

local function command_present(names)
  for _, name in ipairs(names) do
    if vim.fn.exists(":" .. name) == 2 then
      return name
    end
  end
  return nil
end

local function runtime_file_present(patterns)
  for _, pattern in ipairs(patterns) do
    if #vim.api.nvim_get_runtime_file(pattern, false) > 0 then
      return pattern
    end
  end
  return nil
end

local conflict_groups = {
  list = {
    modules = { "mkdnflow", "markdown-plus" },
    commands = { "MkdnEnter", "MkdnToggleToDo", "MkdnIndent" },
    files = {
      "autoload/bullets.vim",
      "plugin/bullets.vim",
      "ftplugin/markdown/bullets.vim",
      "autoload/autolist.vim",
      "plugin/autolist.vim",
      "autoload/vim_markdown.vim",
    },
  },
  paste = {
    modules = { "img-clip", "img_clip", "markdown-paste-image", "paste-image" },
    commands = { "ImgClipPaste", "PasteImage", "MarkdownPasteImage" },
    files = { "ftplugin/markdown/md-img-paste.vim", "plugin/md-img-paste.vim" },
  },
  table = {
    modules = { "table-mode" },
    commands = { "TableModeEnable", "Tableize" },
  },
  toc = {
    modules = { "markdown-toc" },
    commands = { "GenTocGFM", "UpdateToc" },
  },
}

local conflicts_cache = nil

--- Return a table of detected conflicting plugins keyed by feature. The result
--- is cached because runtime-path scans would otherwise run for every Markdown
--- buffer opened during a session.
function M.detected_conflicts()
  if conflicts_cache then
    return conflicts_cache
  end
  local result = {}
  for feature, spec in pairs(conflict_groups) do
    local name = nil
    for _, mod in ipairs(spec.modules) do
      if module_present(mod) then
        name = mod
        break
      end
    end
    if not name and spec.commands then
      name = command_present(spec.commands)
    end
    if not name and spec.files then
      name = runtime_file_present(spec.files)
    end
    if name then
      result[feature] = name
    end
  end
  conflicts_cache = result
  return result
end

function M.invalidate_conflicts()
  conflicts_cache = nil
end

--- Whether a conflicting plugin is installed for `feature`.
function M.has_conflict(feature)
  if config.get().avoid_plugin_conflicts == false then
    return false
  end
  local spec = conflict_groups[feature]
  if not spec then
    return false
  end
  local conflicts = M.detected_conflicts()
  return conflicts[feature] ~= nil
end

local function mapping_exists(bufnr, mode, lhs)
  local ok, map = pcall(vim.api.nvim_buf_call, bufnr, function()
    return vim.fn.maparg(lhs, mode, false, true)
  end)
  return ok and type(map) == "table" and next(map) ~= nil
end

local function in_fenced_code(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row, false)
  local char, len = nil, 0
  for _, line in ipairs(lines) do
    if char then
      local close = line:match(fence_close_patterns[char])
      if close and #close >= len then
        char, len = nil, 0
      end
    else
      local marker = line:match("^%s*(`+)") or line:match("^%s*(~+)")
      if marker and #marker >= 3 then
        char, len = marker:sub(1, 1), #marker
      end
    end
  end
  return char ~= nil
end

local function parse_list_line(line)
  local indent, bullet, space, content = line:match("^(%s*)([-+*])(%s+)(.*)$")
  if bullet then
    local checkbox = content:match("^(%[[ xX%-]%]%s+)")
    if checkbox then
      local rest = content:sub(#checkbox + 1)
      return {
        indent = indent,
        continuation = indent .. bullet .. space .. "[ ] ",
        empty = util.trim(rest) == "",
      }
    end
    return {
      indent = indent,
      continuation = indent .. bullet .. space,
      empty = util.trim(content) == "",
    }
  end

  local oindent, num, delim, ospace, ocontent = line:match("^(%s*)(%d+)([%.%)])(%s+)(.*)$")
  if num then
    local width = #num
    local next_num = tostring((tonumber(num) or 0) + 1)
    if #next_num < width then
      next_num = string.rep("0", width - #next_num) .. next_num
    end
    return {
      indent = oindent,
      continuation = oindent .. next_num .. delim .. ospace,
      empty = util.trim(ocontent) == "",
    }
  end

  local qindent, qmark, qspace, qcontent = line:match("^(%s*)(>+)(%s?)(.*)$")
  if qmark then
    return {
      indent = qindent,
      continuation = qindent .. qmark .. (qspace ~= "" and qspace or " "),
      empty = util.trim(qcontent) == "",
    }
  end
  return nil
end

--- Insert a newline in insert mode, continuing Markdown lists, tasks and
--- blockquotes. On an empty item the marker is removed instead.
function M.newline()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""

  local function fallback()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "n", false)
  end

  if in_fenced_code(bufnr, row) then
    fallback()
    return false
  end
  local info = parse_list_line(line)
  if not info or col < #info.indent then
    fallback()
    return false
  end

  if info.empty then
    local replacement = info.indent:gsub("%s+$", "")
    local ok = pcall(vim.api.nvim_buf_set_text, bufnr, row, 0, row, #line, { replacement })
    if ok then
      pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, #replacement })
    end
    return true
  end

  local before = line:sub(1, col)
  local after = line:sub(col + 1)
  local ok = pcall(vim.api.nvim_buf_set_text, bufnr, row, 0, row, #line, {
    before,
    info.continuation .. after,
  })
  if ok then
    pcall(vim.api.nvim_win_set_cursor, 0, { row + 2, #info.continuation })
  end
  return ok
end

local function toggle_checkbox_line(bufnr, row)
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1]
  if not line then
    return false
  end
  local prefix, mark = line:match("^(%s*[-+*]%s+%[)([ xX%-])")
  if not prefix then
    prefix, mark = line:match("^(%s*%d+[%.%)]%s+%[)([ xX%-])")
  end
  if prefix then
    local replacement = (mark == " " or mark == "-") and "x" or " "
    local col = #prefix
    return pcall(vim.api.nvim_buf_set_text, bufnr, row, col, row, col + 1, { replacement })
  end

  local lead, bullet, rest = line:match("^(%s*)([-+*])%s+(.*)$")
  if not lead then
    lead, bullet, rest = line:match("^(%s*)(%d+[%.%)])%s+(.*)$")
  end
  if lead and bullet then
    return pcall(vim.api.nvim_buf_set_lines, bufnr, row, row + 1, false, {
      lead .. bullet .. " [ ] " .. rest,
    })
  end
  return false
end

--- Toggle Markdown task list checkboxes on the given 1-based line range.
function M.toggle_checkbox(line1, line2)
  local bufnr = vim.api.nvim_get_current_buf()
  local current = vim.api.nvim_win_get_cursor(0)[1]
  line1 = line1 or current
  line2 = line2 or line1
  if line1 > line2 then
    line1, line2 = line2, line1
  end
  local changed = false
  for row = line1 - 1, line2 - 1 do
    if toggle_checkbox_line(bufnr, row) then
      changed = true
    end
  end
  return changed
end

local formats = {
  bold = { open = "**", close = "**" },
  italic = { open = "*", close = "*" },
  code = { open = "`", close = "`" },
  strike = { open = "~~", close = "~~" },
  highlight = { open = "==", close = "==" },
}

local function range_text(bufnr, sr, sc, er, ec)
  local lines = vim.api.nvim_buf_get_lines(bufnr, sr, er + 1, false)
  if #lines == 0 then
    return ""
  end
  if #lines == 1 then
    return lines[1]:sub(sc + 1, ec)
  end
  lines[1] = lines[1]:sub(sc + 1)
  lines[#lines] = lines[#lines]:sub(1, ec)
  return table.concat(lines, "\n")
end

local function replace_range(bufnr, range, text)
  local lines = util.split_lines(tostring(text or ""):gsub("\r\n", "\n"), "\n")
  return pcall(vim.api.nvim_buf_set_text, bufnr, range.sr, range.sc, range.er, range.ec, lines)
end

local function word_range(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1]
  if not line or line == "" then
    return nil
  end
  local col = math.min(cursor[2] + 1, #line)
  local function word_byte(b)
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90)
      or (b >= 97 and b <= 122) or b == 95 or b == 45 or b >= 128
  end
  if not word_byte(line:byte(col)) then
    return nil
  end
  local start = col
  while start > 1 and word_byte(line:byte(start - 1)) do
    start = start - 1
  end
  local finish = col
  while finish < #line and word_byte(line:byte(finish + 1)) do
    finish = finish + 1
  end
  return {
    bufnr = bufnr,
    sr = row,
    sc = start - 1,
    er = row,
    ec = finish,
    text = line:sub(start, finish),
  }
end

local function visual_range(bufnr)
  local mode = vim.fn.visualmode()
  local start_pos = vim.fn.getpos("'<")
  local end_pos = vim.fn.getpos("'>")
  local sr, sc, er, ec
  if start_pos[2] < end_pos[2] or (start_pos[2] == end_pos[2] and start_pos[3] <= end_pos[3]) then
    sr, sc, er, ec = start_pos[2] - 1, start_pos[3] - 1, end_pos[2] - 1, end_pos[3]
  else
    sr, sc, er, ec = end_pos[2] - 1, end_pos[3] - 1, start_pos[2] - 1, start_pos[3]
  end
  local start_line = vim.api.nvim_buf_get_lines(bufnr, sr, sr + 1, false)[1] or ""
  local end_line = vim.api.nvim_buf_get_lines(bufnr, er, er + 1, false)[1] or ""
  if mode == "V" then
    sc = 0
    ec = #end_line
  end
  sc = math.max(0, math.min(sc, #start_line))
  ec = math.max(0, math.min(ec, #end_line))
  return {
    bufnr = bufnr,
    sr = sr,
    sc = sc,
    er = er,
    ec = ec,
    text = range_text(bufnr, sr, sc, er, ec),
  }
end

--- Toggle inline Markdown formatting around the word under the cursor
--- (`opts.use_visual = true` uses the last visual selection instead).
function M.toggle_format(kind, opts)
  local spec = formats[kind]
  if not spec then
    return false
  end
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local range = opts.use_visual and visual_range(bufnr) or word_range(bufnr)
  if not range or range.text == "" then
    return false
  end
  local open, close = spec.open, spec.close
  local text = range.text

  if #text > #open + #close
    and text:sub(1, #open) == open
    and text:sub(#text - #close + 1) == close then
    return replace_range(bufnr, range, text:sub(#open + 1, #text - #close))
  end

  local first_line = vim.api.nvim_buf_get_lines(bufnr, range.sr, range.sr + 1, false)[1] or ""
  local last_line = vim.api.nvim_buf_get_lines(bufnr, range.er, range.er + 1, false)[1] or ""
  local before = first_line:sub(1, range.sc)
  local after = last_line:sub(range.ec + 1)
  if #before >= #open and before:sub(-#open) == open
    and #after >= #close and after:sub(1, #close) == close then
    local expanded = {
      sr = range.sr,
      sc = range.sc - #open,
      er = range.er,
      ec = range.ec + #close,
    }
    return replace_range(bufnr, expanded, text)
  end

  local close_ok = pcall(vim.api.nvim_buf_set_text, bufnr, range.er, range.ec, range.er, range.ec, { close })
  if not close_ok then
    return false
  end
  local open_ok = pcall(vim.api.nvim_buf_set_text, bufnr, range.sr, range.sc, range.sr, range.sc, { open })
  return open_ok
end

--- Install conflict-safe editing keymaps on a Markdown buffer.
function M.attach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cfg = config.get()
  if cfg.markdown_editing == false or not cfg.keymaps then
    return false
  end
  if M.has_conflict("list") then
    return false
  end
  if mapping_exists(bufnr, "i", "<CR>") then
    return false
  end
  vim.keymap.set("i", "<CR>", function()
    M.newline()
  end, {
    buffer = bufnr,
    silent = true,
    desc = "Foam: smart Markdown list newline",
  })
  return true
end

return M
