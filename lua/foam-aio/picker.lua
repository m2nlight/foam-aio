local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")
local tools = require("foam-aio.tools")
local local_tools = require("foam-aio.local_tools")

local M = {}

-- Local Lua implementations are the default. External binaries are only used
-- when explicitly requested or when the vault is large enough to justify them.
local function use_external()
  local backend = config.get().picker_backend or "local"
  if backend == "local" then
    return false
  end
  if backend == "tools" then
    return true
  end
  local count = #index.build().entries
  return count > (tonumber(config.get().picker_external_threshold) or 2000)
end

function M.fzf()
  return tools.fzf()
end

local function extension_args(flag)
  local args = {}
  for _, ext in ipairs(config.get().notes_extensions or { "md", "markdown" }) do
    args[#args + 1] = flag
    args[#args + 1] = "*." .. ext
  end
  return args
end

local function run(cmd)
  local ok, output = pcall(vim.fn.systemlist, cmd)
  if not ok or vim.v.shell_error ~= 0 then
    return {}
  end
  return output
end

-- List note files from the in-memory index by default, with fd/rg available
-- for large vaults.
function M.list_files(root)
  root = root or index.find_root()
  if not use_external() then
    local paths = local_tools.list_files(root)
    if #paths > 0 then
      return paths
    end
  end
  local exts = config.get().notes_extensions or { "md", "markdown" }
  local cmd = nil
  local lister = tools.resolve("fd")
  if lister then
    if lister.kind == "find" then
      cmd = { lister.path, root, "-type", "f", "(" }
      for i, ext in ipairs(exts) do
        if i > 1 then
          cmd[#cmd + 1] = "-o"
        end
        cmd[#cmd + 1] = "-iname"
        cmd[#cmd + 1] = "*." .. ext
      end
      cmd[#cmd + 1] = ")"
    else
      cmd = { lister.path, "--type", "f", "--color", "never" }
      for _, ext in ipairs(exts) do
        cmd[#cmd + 1] = "--extension"
        cmd[#cmd + 1] = ext
      end
      cmd[#cmd + 1] = "."
      cmd[#cmd + 1] = root
    end
  else
    local searcher = tools.resolve("rg")
    if searcher and searcher.kind == "rg" then
      cmd = { searcher.path, "--files", "--color", "never" }
      for _, arg in ipairs(extension_args("-g")) do
        cmd[#cmd + 1] = arg
      end
      cmd[#cmd + 1] = root
    end
  end

  local paths = {}
  if cmd then
    for _, line in ipairs(run(cmd)) do
      if line ~= "" then
        paths[#paths + 1] = util.normalize(line)
      end
    end
  end
  if #paths == 0 then
    for _, entry in ipairs(index.build().entries) do
      paths[#paths + 1] = entry.path
    end
  end
  return paths
end

-- Search note contents in Lua; rg is used only for large vaults.
function M.search_files(query, root)
  if util.trim(query) == "" then
    return {}
  end
  root = root or index.find_root()
  local searcher = tools.resolve("rg")
  if not use_external() or not searcher then
    return local_tools.search_files(query, root)
  end
  local exts = config.get().notes_extensions or { "md", "markdown" }
  local cmd
  if searcher.kind == "grep" then
    -- Portable flags only: GNU/BSD/BusyBox/mingw all support these, whereas
    -- `--include` is a GNU-ism. Results are filtered by extension below.
    cmd = { searcher.path, "-r", "-I", "-l", "-i", "-F" }
  else
    cmd = { searcher.path, "-l", "-i", "--color", "never" }
    for _, arg in ipairs(extension_args("-g")) do
      cmd[#cmd + 1] = arg
    end
  end
  cmd[#cmd + 1] = "--"
  cmd[#cmd + 1] = query
  cmd[#cmd + 1] = root
  local paths = {}
  for _, line in ipairs(run(cmd)) do
    if line ~= "" and util.has_ext(line, exts) then
      paths[#paths + 1] = util.normalize(line)
    end
  end
  if #paths == 0 then
    return local_tools.search_files(query, root)
  end
  return paths
end

local function display_line(path)
  local entry = index.build().by_path[index.key(path)]
  local title = entry and (entry.title or entry.stem) or vim.fn.fnamemodify(path, ":t:r")
  -- fzf displays only the first field; the absolute path stays in the second.
  return title .. "\t" .. path
end

local function path_from_line(line)
  return line:match("\t(.*)$") or line
end

-- Rank/filter candidates in Lua by default; fzf is opt-in.
function M.rank(query, lines)
  if not use_external() or not M.fzf() then
    return local_tools.rank(query, lines)
  end
  if util.trim(query) == "" then
    return lines
  end
  local filtered = vim.fn.systemlist({ M.fzf(), "--filter=" .. query }, lines)
  if vim.v.shell_error == 0 and #filtered > 0 then
    return filtered
  end
  return lines
end

-- Open an interactive picker. Uses the native Lua float by default, fzf when
-- explicitly enabled. Returns true when a picker was launched.
function M.fzf_pick(lines, prompt, query, callback)
  if #lines == 0 then
    return false
  end
  if not use_external() or not M.fzf() then
    return local_tools.pick(lines, prompt, function(line)
      callback(line and path_from_line(line) or nil)
    end, query)
  end
  local fzf = M.fzf()

  local candidates_file = vim.fn.tempname()
  local result_file = vim.fn.tempname()
  vim.fn.writefile(lines, candidates_file)

  local q = util.trim(query or "")
  local query_part = q ~= "" and (' --query="' .. q:gsub('"', "") .. '"') or ""
  local cmd = '"' .. fzf .. '" --prompt="' .. (prompt or "Foam") .. '> " --no-multi'
    .. ' --delimiter="\\t" --with-nth=1' .. query_part
    .. ' < "' .. candidates_file .. '" > "' .. result_file .. '"'

  local buf = vim.api.nvim_create_buf(false, true)
  local width = math.min(100, vim.o.columns - 4)
  local height = math.min(20, vim.o.lines - 4)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = 2,
    col = 2,
    style = "minimal",
    border = "rounded",
  })

  vim.fn.termopen(cmd, {
    on_exit = function(_, code)
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_close(win, true)
        end
        local picked = nil
        if code == 0 then
          local output = vim.fn.readfile(result_file)
          if output[1] then
            picked = path_from_line(output[1])
          end
        end
        os.remove(candidates_file)
        os.remove(result_file)
        callback(picked)
      end)
    end,
  })
  vim.cmd("startinsert")
  return true
end

-- Pick a note path. Uses fd/rg for candidates, fzf for ranking and UI, and
-- falls back to vim.ui.select when external tools are unavailable.
function M.pick(opts)
  opts = opts or {}
  local query = opts.query or ""
  local root = opts.root or index.find_root()
  local callback = opts.callback or function() end
  local prompt = opts.prompt or "Foam"

  local paths = M.list_files(root)
  local seen = {}
  for _, path in ipairs(paths) do
    seen[index.key(path)] = true
  end
  for _, path in ipairs(M.search_files(query, root)) do
    if not seen[index.key(path)] then
      seen[index.key(path)] = true
      paths[#paths + 1] = path
    end
  end

  local lines = {}
  for _, path in ipairs(paths) do
    lines[#lines + 1] = display_line(path)
  end
  lines = M.rank(query, lines)

  if M.fzf_pick(lines, prompt, query, callback) then
    return
  end

  vim.ui.select(lines, {
    prompt = prompt,
    format_item = function(line)
      local title = line:match("^(.-)\t") or line
      return title .. "  " .. util.relpath(path_from_line(line), root)
    end,
  }, function(choice)
    callback(choice and path_from_line(choice) or nil)
  end)
end

return M
