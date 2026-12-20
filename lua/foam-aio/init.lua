local util = require("foam-aio.util")
local config = require("foam-aio.config")

-- Submodules are loaded lazily so `require("foam-aio")` and setup() stay cheap:
-- each module is required the first time one of its functions is used, and the
-- export table resolves module names the same way on demand.
local function lazy(modname)
  local loaded
  return setmetatable({}, {
    __index = function(_, key)
      loaded = loaded or require("foam-aio." .. modname)
      return loaded[key]
    end,
  })
end

local exports = {
  index = "index",
  template = "template",
  graph = "graph",
  diagnostics = "diagnostics",
  completion = "completion",
  blink = "blink",
  preview = "preview",
  table = "table",
  slash = "slash",
  picker = "picker",
  tags_panel = "tags",
  tools = "tools",
  downloader = "downloader",
  assets = "assets",
  format = "format",
  lsp = "lsp",
  toc = "toc",
  linkrefs = "linkrefs",
  resources = "resources",
  url = "url",
  paste = "paste",
  edit = "edit",
}

local M = setmetatable({}, {
  __index = function(t, key)
    local modname = exports[key]
    if not modname then
      return nil
    end
    local mod = require("foam-aio." .. modname)
    rawset(t, key, mod)
    return mod
  end,
})

-- Expose metadata so plugin managers and scripts can read it without digging
-- into the config module. The source of truth lives in config.lua.
M.version = config.version
M.description = config.description

local commands_registered = false
local tools_ensure_scheduled = false

local index = lazy("index")
local template = lazy("template")
local diagnostics = lazy("diagnostics")
local graph = lazy("graph")
local table_edit = lazy("table")
local slash = lazy("slash")
local picker = lazy("picker")
local tags = lazy("tags")
local tools = lazy("tools")
local downloader = lazy("downloader")
local assets = lazy("assets")
local format = lazy("format")
local lsp = lazy("lsp")
local toc = lazy("toc")
local linkrefs = lazy("linkrefs")
local resources = lazy("resources")
local url_resolver = lazy("url")
local paste_mod = lazy("paste")
local edit = lazy("edit")

local function relative_path(target, from_dir)
  local function segments(path)
    local result = {}
    for part in util.normalize(path):gsub("\\", "/"):gmatch("[^/]+") do
      result[#result + 1] = part
    end
    return result
  end

  local to, from = segments(target), segments(from_dir)
  local common = 0
  while common < #to and common < #from and to[common + 1]:lower() == from[common + 1]:lower() do
    common = common + 1
  end

  local parts = {}
  for _ = common + 1, #from do
    parts[#parts + 1] = ".."
  end
  for i = common + 1, #to do
    parts[#parts + 1] = to[i]
  end
  return table.concat(parts, "/")
end

local function link_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local pos = 1

  while true do
    local start_index, open_end = line:find("[[", pos, true)
    if not start_index then
      break
    end
    local close_start = line:find("]]", open_end + 1, true)
    if not close_start then
      break
    end
    local finish = close_start + 1
    if col >= start_index and col <= finish then
      return line:sub(open_end + 1, close_start - 1), lnum
    end
    pos = finish + 1
  end

  return nil
end

local function goto_target(target, parts, command)
  vim.cmd((command or "edit") .. " " .. vim.fn.fnameescape(target.path))

  local wanted = parts and (parts.heading or parts.block)
  if not wanted then
    return
  end

  local wanted_key = index.key(wanted)
  for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, true)) do
    if parts.heading then
      local hashes, heading = line:match("^(#+)%s*(.-)%s*$")
      if hashes and index.key(heading) == wanted_key then
        vim.api.nvim_win_set_cursor(0, { i, 0 })
        return
      end
    elseif line:find("%^" .. util.escape(parts.block) .. "%s*$") then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
      return
    end
  end
end

function M.follow_link(command)
  local raw = link_at_cursor()
  if not raw then
    util.notify("No wiki link under cursor", "INFO")
    return
  end

  local target, parts = index.resolve_link(raw, index.entry_for_buf(0))
  local picker_mode = config.get().link_picker or "unresolved"

  if target and picker_mode ~= "always" then
    goto_target(target, parts, command)
    return
  end
  if picker_mode == "off" then
    if not target and config.get().create_missing_note ~= false then
      local path = template.create_from_title(parts.base)
      if path then
        util.notify("Created note: " .. vim.fn.fnamemodify(path, ":t"), "INFO")
        target = { path = path }
      end
    end
    if not target then
      util.notify("Unresolved wiki link: " .. raw, "WARN")
      return
    end
    goto_target(target, parts, command)
    return
  end

  picker.pick({
    query = parts.base,
    prompt = "Foam link target",
    callback = function(path)
      if path then
        goto_target({ path = path }, parts, command)
      elseif target then
        goto_target(target, parts, command)
      elseif config.get().create_missing_note ~= false then
        local created = template.create_from_title(parts.base)
        if created then
          util.notify("Created note: " .. vim.fn.fnamemodify(created, ":t"), "INFO")
          goto_target({ path = created }, parts, command)
        end
      else
        util.notify("Unresolved wiki link: " .. raw, "WARN")
      end
    end,
  })
end

M.open_link = M.follow_link

function M.insert_link(arg)
  local style = util.trim(arg or "")
  if style == "" then
    style = config.get().link_style or "wiki"
  end
  if style ~= "wiki" and style ~= "github" then
    util.notify("Unknown link style: " .. style, "WARN")
    return
  end

  local idx = index.build()
  if #idx.entries == 0 then
    util.notify("No notes indexed", "WARN")
    return
  end

  picker.pick({
    prompt = "Foam link",
    root = idx.root,
    callback = function(path)
      if not path then
        return
      end
      local choice = idx.by_path[index.key(path)]
      if not choice then
        local stem = vim.fn.fnamemodify(path, ":t:r")
        choice = { path = path, title = stem, stem = stem, rel = util.relpath(path, idx.root) }
      end
      local title = choice.title or choice.stem
      local insert
      if style == "github" then
        local current_path = vim.api.nvim_buf_get_name(0)
        local current_dir = current_path ~= "" and vim.fn.fnamemodify(current_path, ":h") or idx.root
        local rel = relative_path(choice.path, current_dir)
        insert = "[" .. title .. "](" .. util.uri_encode(rel) .. ")"
      else
        insert = "[[" .. title .. "]]"
      end
      local cursor = vim.api.nvim_win_get_cursor(0)
      local line_number, col = cursor[1], cursor[2]
      local line = vim.api.nvim_get_current_line()
      vim.api.nvim_set_current_line(line:sub(1, col) .. insert .. line:sub(col + 1))
      vim.api.nvim_win_set_cursor(0, { line_number, col + #insert })

      if style == "github" then
        return
      end

      local cfg = config.get()
      local buffer_path = vim.api.nvim_buf_get_name(0)
      local buffer_name = vim.fn.fnamemodify(buffer_path, ":t")
      if not cfg.add_definition_on_insert
        or not util.has_ext(buffer_name, cfg.notes_extensions)
        or index.key(buffer_path) == index.key(choice.path) then
        return
      end

      local rel = util.relpath(choice.path, idx.root)
      if cfg.link_definitions == "withoutExtensions" then
        rel = util.strip_ext(rel)
      end

      local definition = string.format("[%s]: <%s> \"%s\"", title, util.uri_encode(rel), title)
      local lines = vim.api.nvim_buf_get_lines(0, 0, -1, true)
      for _, existing in ipairs(lines) do
        if existing:match("^%s*%[" .. util.escape(title) .. "%]%s*:") then
          return
        end
      end

      while #lines > 0 and lines[#lines] == "" do
        table.remove(lines)
      end
      table.insert(lines, "")
      table.insert(lines, definition)
      vim.api.nvim_buf_set_lines(0, 0, -1, true, lines)
    end,
  })
end

function M.backlinks()
  local current = index.entry_for_buf(0)
  if not current then
    util.notify("Current buffer is not in the Foam workspace", "WARN")
    return
  end

  local idx = index.build()
  local items = {}
  for _, link in ipairs(idx.backlinks[index.key(current.path)] or {}) do
    table.insert(items, {
      filename = link.source.path,
      lnum = link.lnum,
      col = 1,
      text = link.text,
    })
  end
  util.qf_list(items, "Foam backlinks: " .. (current.title or current.rel))
end

local function collect_tags()
  local idx = index.build()
  local tags, seen = {}, {}
  for _, entry in ipairs(idx.entries) do
    for _, tag in ipairs(entry.tags) do
      local k = tag:lower()
      if not seen[k] then
        seen[k] = true
        table.insert(tags, tag)
      end
    end
  end
  table.sort(tags, function(a, b)
    return a:lower() < b:lower()
  end)
  return tags
end

function M.tags(arg)
  local tags = collect_tags()
  if #tags == 0 then
    util.notify("No tags found", "INFO")
    return
  end

  local function show(tag)
    local idx = index.build()
    local items = {}
    local wanted = tag:lower()
    for _, entry in ipairs(idx.entries) do
      for _, entry_tag in ipairs(entry.tags) do
        if entry_tag:lower() == wanted then
          table.insert(items, {
            filename = entry.path,
            lnum = 1,
            col = 1,
            text = (entry.title or entry.stem) .. "  " .. entry.rel,
          })
          break
        end
      end
    end
    util.qf_list(items, "Foam tag: " .. tag)
  end

  arg = util.trim(arg)
  if arg ~= "" then
    show(arg)
    return
  end

  vim.ui.select(tags, { prompt = "Foam tag" }, show)
end

function M.search(arg)
  local needle = util.trim(arg)
  if needle == "" then
    needle = util.trim(vim.fn.input("Foam search: "))
  end
  if needle == "" then
    return
  end

  local idx = index.build()
  local lower = needle:lower()
  local items = {}
  for _, entry in ipairs(idx.entries) do
    if (entry.title or entry.stem):lower():find(lower, 1, true) then
      table.insert(items, {
        filename = entry.path,
        lnum = 1,
        col = 1,
        text = entry.title or entry.stem,
      })
    end
    for lnum, line in ipairs(entry.lines) do
      if line:lower():find(lower, 1, true) then
        table.insert(items, {
          filename = entry.path,
          lnum = lnum,
          col = 1,
          text = line,
        })
      end
    end
  end
  util.qf_list(items, "Foam search: " .. needle)
end

function M.check_links()
  local idx = index.build(true)
  local items = {}
  for _, problem in ipairs(idx.unresolved) do
    local prefix = problem.kind == "definition" and "Missing link target: " or "Unresolved wiki link: "
    table.insert(items, {
      filename = problem.source.path,
      lnum = problem.lnum,
      col = 1,
      text = prefix .. problem.raw,
    })
  end
  util.qf_list(items, "Foam unresolved links")
end

function M.rename(arg)
  local current = index.entry_for_buf(0)
  if not current then
    util.notify("Current buffer is not in the Foam workspace", "WARN")
    return
  end
  if vim.bo.modified then
    util.notify("Save the buffer before renaming", "WARN")
    return
  end

  local new_name = util.trim(arg)
  if new_name == "" then
    new_name = util.trim(vim.fn.input("Foam rename to: "))
  end
  if new_name == "" then
    return
  end

  local new_path, err = index.rename_entry(current, new_name)
  if not new_path then
    util.notify(err or "Rename failed", "ERROR")
    return
  end

  vim.api.nvim_buf_set_name(0, new_path)
  vim.cmd("edit!")
  local loaded_resources = package.loaded["foam-aio.resources"]
  if loaded_resources then
    loaded_resources.invalidate()
  end
  util.notify("Renamed to " .. vim.fn.fnamemodify(new_path, ":t"), "INFO")
end

function M.new_note(arg)
  return template.new_note(arg)
end

function M.daily(arg)
  return template.daily(arg)
end

function M.slash_command(arg)
  return slash.run_name(arg)
end

function M.graph()
  return graph.open()
end

function M.find(arg)
  picker.pick({
    query = util.trim(arg or ""),
    prompt = "Foam find",
    callback = function(path)
      if path then
        vim.cmd("edit " .. vim.fn.fnameescape(path))
      end
    end,
  })
end

function M.refresh()
  index.invalidate()
  local loaded_resources = package.loaded["foam-aio.resources"]
  if loaded_resources then
    loaded_resources.invalidate()
  end
  util.notify("Foam index refreshed", "INFO")
end

function M.toc()
  return toc.generate()
end

function M.clean_unused_assets()
  local moved = resources.clean_unused()
  if #moved == 0 then
    util.notify("No unused assets found", "INFO")
  else
    local dir = resources.unused_dir_rel(config.get())
    util.notify("Moved " .. #moved .. " unused asset(s) to " .. dir, "INFO")
  end
  return moved
end

function M.table_insert_column()
  return table_edit.insert_column()
end

function M.table_delete_column()
  return table_edit.delete_column()
end

function M.table_insert_row()
  return table_edit.insert_row()
end

function M.table_delete_row()
  return table_edit.delete_row()
end

function M.table_set_alignment(arg)
  return table_edit.set_alignment(arg)
end

function M.resolve_url(arg)
  return url_resolver.resolve(arg)
end

function M.paste_clipboard(arg)
  return paste_mod.paste(arg)
end

function M.toggle_checkbox(line1, line2)
  return edit.toggle_checkbox(line1, line2)
end

function M.toggle_format(kind, opts)
  return edit.toggle_format(kind, opts)
end

function M.edit_newline()
  return edit.newline()
end

-- Resolve the omnifunc lazily so `completion` (and its `index`/`slash`
-- dependencies) is not loaded until <C-x><C-o> is actually invoked.
M.omnifunc = function(...)
  return require("foam-aio.completion").omnifunc(...)
end

local function register_commands()
  if commands_registered then
    return
  end
  commands_registered = true

  vim.api.nvim_create_user_command("FoamFollowLink", function(opts)
    M.follow_link(opts.args)
  end, { nargs = "?", desc = "Foam: follow the wiki link under the cursor" })
  vim.api.nvim_create_user_command("FoamOpenLink", function(opts)
    M.follow_link(opts.args)
  end, { nargs = "?", desc = "Foam: alias of FoamFollowLink" })
  vim.api.nvim_create_user_command("FoamInsertLink", function(opts)
    M.insert_link(opts.args)
  end, {
    nargs = "?",
    desc = "Foam: insert a wiki or GitHub-style link",
    complete = function()
      return { "wiki", "github" }
    end,
  })
  vim.api.nvim_create_user_command("FoamInsertGithubLink", function()
    M.insert_link("github")
  end, { nargs = 0, desc = "Foam: insert a GitHub-clickable Markdown link" })
  vim.api.nvim_create_user_command("FoamResolveUrl", function(opts)
    M.resolve_url(opts.args)
  end, {
    nargs = "?",
    desc = "Foam: resolve HTTP(S) URL titles and update Markdown links asynchronously",
    complete = function()
      return { "all" }
    end,
  })
  vim.api.nvim_create_user_command("FoamUrlTitle", function(opts)
    M.resolve_url(opts.args)
  end, {
    nargs = "?",
    desc = "Foam: alias of FoamResolveUrl",
    complete = function()
      return { "all" }
    end,
  })
  vim.api.nvim_create_user_command("FoamPaste", function(opts)
    M.paste_clipboard(opts.args ~= "" and opts.args or nil)
  end, {
    nargs = "?",
    desc = "Foam: paste clipboard content, resolving URLs and storing resources in assets_dir",
  })
  vim.api.nvim_create_user_command("FoamToggleCheckbox", function(opts)
    if opts.range > 0 then
      edit.toggle_checkbox(opts.line1, opts.line2)
    else
      edit.toggle_checkbox()
    end
  end, { nargs = 0, range = true, desc = "Foam: toggle Markdown task checkboxes" })
  local function format_command(name, kind, desc)
    vim.api.nvim_create_user_command(name, function(opts)
      edit.toggle_format(kind, { use_visual = opts.range > 0 })
    end, { nargs = 0, range = true, desc = desc })
  end
  format_command("FoamToggleBold", "bold", "Foam: toggle **bold** formatting")
  format_command("FoamToggleItalic", "italic", "Foam: toggle *italic* formatting")
  format_command("FoamToggleCode", "code", "Foam: toggle `inline code` formatting")
  format_command("FoamToggleStrike", "strike", "Foam: toggle ~~strikethrough~~ formatting")
  format_command("FoamToggleHighlight", "highlight", "Foam: toggle ==highlight== formatting")
  vim.api.nvim_create_user_command("FoamBacklinks", function()
    M.backlinks()
  end, { nargs = 0, desc = "Foam: show backlinks for the current note" })
  vim.api.nvim_create_user_command("FoamTags", function(opts)
    M.tags(opts.args)
  end, {
    nargs = "?",
    desc = "Foam: list tags or notes with a tag",
    complete = function()
      return collect_tags()
    end,
  })
  vim.api.nvim_create_user_command("FoamSearch", function(opts)
    M.search(opts.args)
  end, { nargs = "?", desc = "Foam: search notes" })
  vim.api.nvim_create_user_command("FoamNewNote", function(opts)
    M.new_note(opts.args)
  end, { nargs = "?", desc = "Foam: create a note from a template" })
  vim.api.nvim_create_user_command("FoamDailyNote", function(opts)
    M.daily(opts.args)
  end, { nargs = "?", desc = "Foam: create or open a daily note" })
  vim.api.nvim_create_user_command("FoamSlash", function(opts)
    M.slash_command(opts.args)
  end, {
    nargs = 1,
    desc = "Foam: run a slash command (e.g. /today)",
    complete = function()
      local names = {}
      for _, command in ipairs(slash.commands) do
        names[#names + 1] = command.name
      end
      return names
    end,
  })
  vim.api.nvim_create_user_command("FoamCheckLinks", function()
    M.check_links()
  end, { nargs = 0, desc = "Foam: list unresolved wiki links" })
  vim.api.nvim_create_user_command("FoamFind", function(opts)
    M.find(opts.args)
  end, { nargs = "?", desc = "Foam: find a note with fd/rg/fzf and open it" })
  vim.api.nvim_create_user_command("FoamRename", function(opts)
    M.rename(opts.args)
  end, { nargs = "?", desc = "Foam: rename a note and update links" })
  vim.api.nvim_create_user_command("FoamGraph", function()
    M.graph()
  end, { nargs = 0, desc = "Foam: generate and open the note graph" })
  vim.api.nvim_create_user_command("FoamRefresh", function()
    M.refresh()
  end, { nargs = 0, desc = "Foam: refresh the note index" })
  vim.api.nvim_create_user_command("FoamVersion", function()
    util.notify("foam-aio " .. tostring(M.version) .. "\n" .. tostring(M.description), "INFO")
  end, { nargs = 0, desc = "foam-aio: show plugin version and description" })
  vim.api.nvim_create_user_command("FoamInit", function(opts)
    local dir = util.trim(opts.args)
    if dir == "" then
      dir = vim.fn.getcwd()
    end
    dir = util.normalize(dir)
    local ok, files = config.init_workspace(dir)
    local lines = {}
    for _, entry in ipairs(files or {}) do
      lines[#lines + 1] = util.relpath(entry.path, dir) .. (entry.created and " (created)" or " (kept)")
    end
    local message = (ok and "Foam workspace initialized in " or "Failed to initialize Foam workspace in ")
      .. dir .. "\n" .. table.concat(lines, "\n")
    util.notify(message, ok and "INFO" or "ERROR")
  end, {
    nargs = "?",
    desc = "foam-aio: initialize a Foam workspace (.foam/, templates, README.md, .gitignore) in a directory",
    complete = "dir",
  })
  vim.api.nvim_create_user_command("FoamPreview", function()
    M.preview.start()
  end, { nargs = 0, desc = "Foam: start the browser live preview" })
  vim.api.nvim_create_user_command("FoamPreviewStop", function()
    stop_preview()
  end, { nargs = 0, desc = "Foam: stop the browser live preview" })
  vim.api.nvim_create_user_command("FoamTableInsertColumn", function()
    M.table_insert_column()
  end, { nargs = 0, desc = "Foam: insert a column after the current one" })
  vim.api.nvim_create_user_command("FoamTableDeleteColumn", function()
    M.table_delete_column()
  end, { nargs = 0, desc = "Foam: delete the column under the cursor" })
  vim.api.nvim_create_user_command("FoamTableInsertRow", function()
    M.table_insert_row()
  end, { nargs = 0, desc = "Foam: insert a row after the current one" })
  vim.api.nvim_create_user_command("FoamTableDeleteRow", function()
    M.table_delete_row()
  end, { nargs = 0, desc = "Foam: delete the row under the cursor" })
  vim.api.nvim_create_user_command("FoamTableSetAlignment", function(opts)
    M.table_set_alignment(opts.args)
  end, {
    nargs = "*",
    desc = "Foam: set table alignment (left/center/right/none, optional all)",
    complete = function()
      return table_edit.complete_alignment()
    end,
  })
  vim.api.nvim_create_user_command("FoamTagsPanel", function(opts)
    tags.open(opts.args)
  end, {
    nargs = "?",
    desc = "foam-aio: open the floating Tags panel",
    complete = function()
      return collect_tags()
    end,
  })
  vim.api.nvim_create_user_command("FoamInstallTools", function(opts)
    local name = util.trim(opts.args)
    if name ~= "" then
      tools.install(name, function(ok, path)
        util.notify(ok and ("Installed " .. name .. ": " .. path) or ("Install failed: " .. tostring(path)),
          ok and "INFO" or "WARN")
      end)
    else
      tools.install_all(function(results)
        for tool, result in pairs(results) do
          util.notify(tool .. ": " .. (result.ok and "ready" or "unavailable"), result.ok and "INFO" or "WARN")
        end
      end)
    end
  end, {
    nargs = "?",
    desc = "foam-aio: download fd/rg/fzf into the local cache",
    complete = function()
      return { "fd", "rg", "fzf" }
    end,
  })
  vim.api.nvim_create_user_command("FoamToolsStatus", function()
    local status = tools.status()
    local lines = {}
    for _, name in ipairs({ "fd", "rg", "fzf" }) do
      local version = status.versions[name]
      if status.kinds[name] and status.kinds[name] ~= name then
        version = "system"
      end
      lines[#lines + 1] = name .. ": " .. tostring(status.tools[name]) .. "  [" .. version .. "]"
    end
    util.notify("Tools:\n" .. table.concat(lines, "\n") .. "\nSources: " .. vim.inspect(status.sources)
      .. "\nCache: " .. status.dir, "INFO")
  end, { nargs = 0, desc = "foam-aio: show tool paths, versions and sources" })
  vim.api.nvim_create_user_command("FoamDownloadAssets", function()
    assets.ensure(function(downloaded, failed)
      util.notify("Preview assets: " .. downloaded .. " downloaded, " .. failed .. " failed", "INFO")
    end)
  end, { nargs = 0, desc = "foam-aio: cache preview libraries for offline use" })

  local function report_update(results)
    local lines = {}
    for _, name in ipairs({ "fd", "rg", "fzf" }) do
      local item = results.tools and results.tools[name]
      if item then
        lines[#lines + 1] = name .. " " .. (item.version or "") .. ": " .. (item.ok and "ready" or "failed")
      end
    end
    if results.assets then
      lines[#lines + 1] = "assets: " .. results.assets.downloaded .. " refreshed, "
        .. results.assets.failed .. " failed"
    end
    util.notify("foam-aio update\n" .. table.concat(lines, "\n"), "INFO")
  end

  vim.api.nvim_create_user_command("FoamUpdateTools", function(opts)
    local what = util.trim(opts.args):lower()
    if what == "" then
      what = "all"
    end
    if what == "assets" then
      assets.ensure(function(downloaded, failed)
        report_update({ assets = { downloaded = downloaded, failed = failed } })
      end, true)
    elseif what == "tools" then
      M.downloader.update_all(function(results)
        report_update({ tools = results })
      end)
    else
      tools.update_all(report_update)
    end
  end, {
    nargs = "?",
    desc = "foam-aio: check releases and update cached tools/assets",
    complete = function()
      return { "all", "tools", "assets" }
    end,
  })
  vim.api.nvim_create_user_command("FoamFormat", function()
    local changed = format.format_buffer(0)
    util.notify(changed and "Markdown formatted" or "No changes", "INFO")
  end, { nargs = 0, desc = "foam-aio: format the current Markdown buffer" })
  vim.api.nvim_create_user_command("FoamFormatToggle", function(opts)
    local value = util.trim(opts.args):lower()
    if value == "on" then
      config.get().format_on_save = true
    elseif value == "off" then
      config.get().format_on_save = false
    else
      config.get().format_on_save = not config.get().format_on_save
    end
    util.notify("Format on save: " .. (config.get().format_on_save and "on" or "off"), "INFO")
  end, {
    nargs = "?",
    desc = "foam-aio: toggle or set format-on-save",
    complete = function()
      return { "on", "off" }
    end,
  })
  vim.api.nvim_create_user_command("FoamCleanUnusedAssets", function()
    M.clean_unused_assets()
  end, {
    nargs = 0,
    desc = "Foam: move unused image/video/attachment files to unused-assets",
  })
  vim.api.nvim_create_user_command("FoamCleanupUnusedAssets", function()
    M.clean_unused_assets()
  end, {
    nargs = 0,
    desc = "Foam: alias of FoamCleanUnusedAssets",
  })
  vim.api.nvim_create_user_command("FoamCleanUpUnusedAssets", function()
    M.clean_unused_assets()
  end, {
    nargs = 0,
    desc = "Foam: alias of FoamCleanUnusedAssets",
  })
  vim.api.nvim_create_user_command("FoamTOC", function()
    M.toc()
  end, {
    nargs = 0,
    desc = "Foam: generate or update a table of contents at the cursor",
  })
  vim.api.nvim_create_user_command("FoamGenerateTOC", function()
    M.toc()
  end, {
    nargs = 0,
    desc = "Foam: alias of FoamTOC",
  })
  vim.api.nvim_create_user_command("FoamUpdateTOC", function()
    M.toc()
  end, {
    nargs = 0,
    desc = "Foam: alias of FoamTOC",
  })
end

-- Stop the preview only if it was actually started; avoids loading the
-- (large) preview module on :FoamPreviewStop or VimLeavePre otherwise.
local function stop_preview()
  local loaded = package.loaded["foam-aio.preview"]
  if loaded then
    loaded.stop()
  end
end

local function cleanup_tracked_assets()
  local loaded = package.loaded["foam-aio.resources"]
  if loaded then
    loaded.cleanup_pending()
  end
end

local function register_autocmds()
  -- `clear = true` lets this run again on every setup() so config-dependent
  -- autocmds (diagnostics, keymaps, format-on-save, startup daily note) always
  -- reflect the latest options, including options passed via lazy.nvim `opts`.
  local group = vim.api.nvim_create_augroup("FoamNvim", { clear = true })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      cleanup_tracked_assets()
      stop_preview()
    end,
  })

  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    pattern = "*",
    callback = function()
      cleanup_tracked_assets()
    end,
  })

  if config.get().open_daily_note_on_startup then
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      callback = function()
        vim.schedule(function()
          template.daily("today")
        end)
      end,
    })
  end

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      -- Update the cached index in memory instead of discarding it and
      -- forcing diagnostics/resources to re-read every note from disk.
      if not index.upsert_buffer(args.buf) then
        index.invalidate()
      end
      if config.get().diagnostics then
        diagnostics.publish(args.buf)
      end
      resources.on_save(args.buf)
    end,
  })

  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      resources.restore_referenced_in_buffer(args.buf)
      if config.get().format_on_save then
        format.format_buffer(args.buf)
      end
      if config.get().toc_auto_update then
        toc.update_buffer(args.buf)
      end
      -- Update definitions first so the cached index (when built from disk)
      -- can also provide the pre-save note lines without another read.
      linkrefs.update_buffer(args.buf)
      resources.capture_before_save(args.buf)
    end,
  })

  vim.api.nvim_create_autocmd("TextChanged", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      resources.on_text_changed(args.buf)
      if config.get().toc_auto_update then
        toc.update_buffer(args.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd("InsertLeave", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      if config.get().toc_auto_update then
        toc.update_buffer(args.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "FileType", "BufReadPost" }, {
    group = group,
    pattern = { "markdown", "*.md", "*.markdown" },
    callback = function(args)
      resources.attach(args.buf)
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      local loaded = package.loaded["foam-aio.resources"]
      if loaded then
        loaded.on_buffer_closed(args.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    pattern = { "*.md", "*.markdown" },
    callback = function(args)
      resources.on_text_changed(args.buf)
      slash.execute()
      completion.auto_trigger_slash()
    end,
  })

  -- Completion plugins may initialize after Foam.setup(); retry registration
  -- whenever a Markdown buffer is opened so `/` candidates reach their UI.
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    callback = function()
      M.completion.register_nvim_cmp()
    end,
  })

  if config.get().diagnostics then
    vim.api.nvim_create_autocmd({ "BufEnter", "BufReadPost" }, {
      group = group,
      pattern = { "*.md", "*.markdown" },
      callback = function(args)
        diagnostics.publish(args.buf)
      end,
    })
  end

  if config.get().enable_lsp then
    vim.api.nvim_create_autocmd("FileType", {
      group = group,
      pattern = "markdown",
      callback = function(args)
        lsp.attach(args.buf)
      end,
    })
  end

  if not config.get().keymaps then
    return
  end

  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    callback = function(args)
      vim.bo[args.buf].omnifunc = "v:lua.foam_aio.omnifunc"
      if vim.fn.maparg("gx", "n") == "" then
        vim.keymap.set("n", "gx", "<cmd>FoamFollowLink<CR>", {
          buffer = args.buf,
          silent = true,
          desc = "Foam: follow wiki link",
        })
      end
      edit.attach(args.buf)
    end,
  })
end

function M.setup(opts)
  -- Discover the workspace root first so that .foam/foam-aio.json can be
  -- loaded as a lower-precedence layer below any explicit setup() options.
  config.setup(opts, index.find_root())
  local loaded_resources = package.loaded["foam-aio.resources"]
  if loaded_resources then
    loaded_resources.invalidate()
  end
  _G.foam_aio = _G.foam_aio or {}
  _G.foam_aio.omnifunc = M.omnifunc
  register_autocmds()
  register_commands()
  -- Attach to nvim-cmp when it is installed; a delayed retry covers setups
  -- where Foam initializes before the completion plugin.
  M.completion.register_nvim_cmp()
  vim.schedule(function()
    M.completion.register_nvim_cmp()
  end)
  -- Local Lua implementations are the default; check for missing CLI tools
  -- only when the picker may actually use them (auto-install or prompt).
  if config.get().picker_backend ~= "local" and not tools_ensure_scheduled then
    tools_ensure_scheduled = true
    vim.defer_fn(function()
      tools.ensure_all()
    end, 300)
  end
end

return M
