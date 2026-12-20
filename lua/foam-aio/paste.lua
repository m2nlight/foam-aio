-- Smart paste for Markdown buffers.
--
-- Clipboard URLs are inserted as Markdown links and their page titles are
-- fetched asynchronously. Local image/video/audio/attachment files are copied
-- into the workspace resource directory (`assets_dir`) and linked with
-- Markdown image syntax or HTML `<video>`/`<audio>` markup. Clipboard images
-- (screenshots) are extracted with the platform's native tooling when present.

local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")
local url_resolver = require("foam-aio.url")

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("foam-aio-paste")

local image_ext = {
  png = true, jpg = true, jpeg = true, gif = true, svg = true, webp = true,
  bmp = true, ico = true, tif = true, tiff = true, avif = true, heic = true,
}
local video_ext = { mp4 = true, webm = true, mov = true, avi = true, mkv = true, m4v = true, ogv = true }
local audio_ext = { mp3 = true, wav = true, m4a = true, ogg = true, flac = true, aac = true }

local function ext_of(path)
  local ext = tostring(path or ""):match("%.([%w]+)$")
  return ext and ext:lower() or ""
end

local function is_asset(path)
  local ext = ext_of(path)
  if ext == "" then
    return false
  end
  for _, configured in ipairs(config.get().asset_extensions or {}) do
    local e = tostring(configured):lower()
    if e:sub(1, 1) == "." then
      e = e:sub(2)
    end
    if e == "*" or e == ext then
      return true
    end
  end
  return false
end

--- Absolute resource directory for the workspace.
function M.assets_dir(root)
  local raw = util.trim(config.get().assets_dir or "assets")
  if raw == "" then
    raw = "assets"
  end
  if raw:match("^%a:/") or raw:sub(1, 1) == "/" then
    return util.normalize(raw)
  end
  local dir = util.normalize(raw):gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "")
  return util.join(root or index.find_root(), dir == "" and "assets" or dir)
end

local function path_under(path, dir)
  local p = util.normalize(path):lower()
  local d = util.normalize(dir):lower():gsub("/+$", "")
  return p == d or p:sub(1, #d + 1) == d .. "/"
end

local function unique_path(dir, name)
  local target = util.join(dir, name)
  if not util.file_exists(target) then
    return target
  end
  local stem, ext = name:match("^(.*)(%.[^.]+)$")
  if not stem then
    stem, ext = name, ""
  end
  local n = 1
  repeat
    target = util.join(dir, stem .. "-" .. n .. ext)
    n = n + 1
  until not util.file_exists(target)
  return target
end

local function sanitize_name(name)
  local base = tostring(name or ""):gsub("\\", "/"):match("([^/]+)$") or "file"
  base = base:gsub('[%c<>:"|?*]', "-")
  base = base:gsub("^%s+", ""):gsub("%s+$", "")
  if base == "" or base == "." or base == ".." then
    base = "file"
  end
  return base
end

local function write_binary(path, data)
  local parent = vim.fn.fnamemodify(path, ":h")
  if parent ~= "" and parent ~= path then
    vim.fn.mkdir(parent, "p")
  end
  local output = io.open(path, "wb")
  if not output then
    return false
  end
  output:write(data)
  output:close()
  return true
end

local function copy_file(src, dst)
  local parent = vim.fn.fnamemodify(dst, ":h")
  if parent ~= "" and parent ~= dst then
    vim.fn.mkdir(parent, "p")
  end
  if uv.fs_copyfile then
    local ok = uv.fs_copyfile(src, dst)
    if ok then
      return true
    end
  end
  local input = io.open(src, "rb")
  if not input then
    return false
  end
  local data = input:read("*a")
  input:close()
  local ok = write_binary(dst, data)
  return ok
end

local function prepare_asset(source_path)
  local root = util.normalize(index.find_root())
  local dir = M.assets_dir(root)
  local source = util.normalize(source_path)
  if not util.file_exists(source) or util.is_dir(source) then
    return nil, root
  end
  if path_under(source, dir) then
    return source, root
  end
  vim.fn.mkdir(dir, "p")
  local target = unique_path(dir, sanitize_name(vim.fn.fnamemodify(source, ":t")))
  if not copy_file(source, target) then
    return nil, root
  end
  return target, root
end

local escape_alt = util.escape_markdown_label
local escape_attr = util.escape_html_attr

local function relative_ref(abs_path, root, note_path)
  if not note_path or note_path == "" then
    note_path = vim.api.nvim_buf_get_name(0)
  end
  local note_dir = note_path ~= "" and vim.fn.fnamemodify(note_path, ":h") or root
  local rel = util.relative_path(abs_path, note_dir)
  return util.uri_encode(rel:gsub("\\", "/"))
end

--- Generated Markdown/HTML markup for a resource file.
function M.markup_for(abs_path, root, title, note_path)
  local ref = relative_ref(abs_path, root, note_path)
  local ext = ext_of(abs_path)
  if image_ext[ext] then
    local label = title and util.trim(title) ~= "" and util.trim(title)
      or vim.fn.fnamemodify(abs_path, ":t:r")
    return "![" .. escape_alt(label) .. "](" .. ref .. ")"
  elseif video_ext[ext] then
    return '<video controls src="' .. escape_attr(ref) .. '"></video>'
  elseif audio_ext[ext] then
    return '<audio controls src="' .. escape_attr(ref) .. '"></audio>'
  end
  local label = title and util.trim(title) ~= "" and util.trim(title)
    or vim.fn.fnamemodify(abs_path, ":t:r")
  return "[" .. escape_alt(label) .. "](" .. ref .. ")"
end

local function insert_text_at(bufnr, row, col, text, opts)
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return nil
  end
  if not vim.bo[bufnr].modifiable then
    return nil
  end
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1]
  if line == nil then
    return nil
  end
  if col > #line then
    col = #line
  end
  text = tostring(text or ""):gsub("\r\n", "\n")
  local lines = util.split_lines(text, "\n")
  local before = line:sub(1, col)
  local after = line:sub(col + 1)
  lines[1] = before .. lines[1]
  lines[#lines] = lines[#lines] .. after
  local ok = pcall(vim.api.nvim_buf_set_text, bufnr, row, 0, row, #line, lines)
  if not ok then
    return nil
  end
  local end_row = row + #lines - 1
  local end_col = #lines[#lines] - #after
  local target_win = opts.winid
  if not (target_win and vim.api.nvim_win_is_valid(target_win)) then
    target_win = vim.api.nvim_get_current_win()
  end
  if vim.api.nvim_win_get_buf(target_win) == bufnr then
    local insert_mode = opts.mode == "i"
    local cursor_col = end_col
    if not insert_mode and cursor_col > 0 then
      cursor_col = cursor_col - 1
    end
    pcall(vim.api.nvim_win_set_cursor, target_win, { end_row + 1, cursor_col })
  end
  return {
    bufnr = bufnr,
    row = row,
    col = col,
    end_row = end_row,
    end_col = end_col,
  }
end

local function current_position()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  return bufnr, cursor[1] - 1, cursor[2], vim.api.nvim_get_current_win()
end

local function insert_at_cursor(text, opts)
  local bufnr, row, col, winid = current_position()
  opts = opts or {}
  opts.winid = opts.winid or winid
  opts.mode = opts.mode or (vim.fn.mode():sub(1, 1) == "i" and "i" or nil)
  return insert_text_at(bufnr, row, col, text, opts)
end

local function apply_extmark(bufnr, mark_id, text)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return false
  end
  local pos = vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, mark_id, { details = true })
  if not pos or #pos < 2 then
    return false
  end
  local row, col = pos[1], pos[2]
  local details = pos[3] or {}
  local end_row = details.end_row or row
  local end_col = details.end_col or col
  if end_col < col then
    end_col = col
  end
  if end_col == col then
    end_row = row
  end
  local ok = pcall(vim.api.nvim_buf_set_text, bufnr, row, col, end_row, end_col, { text })
  if ok then
    pcall(vim.api.nvim_buf_del_extmark, bufnr, ns, mark_id)
  end
  return ok
end

local function to_local_path(value)
  local s = util.trim(value or "")
  if s == "" then
    return nil
  end
  if #s >= 2 and ((s:sub(1, 1) == '"' and s:sub(-1) == '"')
    or (s:sub(1, 1) == "'" and s:sub(-1) == "'")) then
    s = s:sub(2, -2)
  end
  if s:match("^file://") then
    local ok, converted = pcall(vim.uri_to_fname, s)
    if ok and converted and converted ~= "" then
      s = converted
    else
      s = s:gsub("^file://", "")
      if vim.fn.has("win32") == 1 and s:match("^/[%a]:/") then
        s = s:sub(2)
      end
    end
  end
  if s:sub(1, 2) == "~/" then
    s = vim.fn.expand(s)
  end
  return util.normalize(s)
end

local function resource_extension(url)
  local path = tostring(url or ""):gsub("[?#].*$", "")
  local name = path:match("([^/]+)$") or ""
  local ext = ext_of(name)
  if ext == "" then
    return nil
  end
  if image_ext[ext] or video_ext[ext] or audio_ext[ext] then
    return ext
  end
  return nil
end

local function url_base_name(url, fallback_ext)
  local path = tostring(url or ""):gsub("[?#].*$", "")
  local base = path:match("([^/]+)$") or ""
  if base == "" then
    base = "download"
  end
  local ok, decoded = pcall(util.uri_decode, base)
  if ok and decoded and decoded ~= "" then
    base = decoded
  end
  base = sanitize_name(base)
  if ext_of(base) == "" and fallback_ext then
    base = base .. "." .. fallback_ext
  end
  return base
end

local function handle_media_url(target_url, info, opts)
  local downloader = require("foam-aio.downloader")
  local root = util.normalize(index.find_root())
  local dir = M.assets_dir(root)
  vim.fn.mkdir(dir, "p")
  local ext = resource_extension(target_url)
  local base_name = url_base_name(target_url, ext)
  local target = unique_path(dir, base_name)
  local bufnr = info.bufnr
  local note_path = vim.api.nvim_buf_get_name(bufnr)

  local placeholder
  if image_ext[ext] then
    local stem = util.trim(base_name:gsub("%.[^.]+$", ""))
    placeholder = "![" .. escape_alt(stem) .. "](" .. target_url .. ")"
  elseif video_ext[ext] then
    placeholder = '<video controls src="' .. escape_attr(target_url) .. '"></video>'
  else
    placeholder = '<audio controls src="' .. escape_attr(target_url) .. '"></audio>'
  end
  local inserted = insert_text_at(bufnr, info.row, info.col, placeholder, opts)
  if not inserted then
    return
  end
  local mark_id = vim.api.nvim_buf_set_extmark(bufnr, ns, inserted.row, inserted.col, {
    end_row = inserted.end_row,
    end_col = inserted.end_col,
    right_gravity = true,
    end_right_gravity = false,
  })
  if not mark_id then
    return
  end

  downloader.download(target_url, target, function(ok)
    if not ok or not util.file_exists(target) then
      if util.file_exists(target) then
        pcall(uv.fs_unlink, target)
      end
      if vim.api.nvim_buf_is_valid(bufnr) then
        pcall(vim.api.nvim_buf_del_extmark, bufnr, ns, mark_id)
      end
      return
    end
    local markup = M.markup_for(target, root, nil, note_path)
    apply_extmark(bufnr, mark_id, markup)
  end)
end

local function handle_url(target_url)
  local bufnr, row, col, winid = current_position()
  local info = insert_text_at(bufnr, row, col, "[" .. target_url .. "](" .. target_url .. ")", {
    winid = winid,
    mode = vim.fn.mode():sub(1, 1) == "i" and "i" or nil,
  })
  if not info then
    return
  end
  url_resolver.update_label_at(
    bufnr,
    row,
    col + 1,
    col + 1 + #target_url,
    target_url,
    { notify_errors = true }
  )
end

local function handle_paths(text)
  local raw_lines = util.split_lines(text:gsub("\r\n", "\n"), "\n")
  local paths = {}
  for _, line in ipairs(raw_lines) do
    local trimmed = util.trim(line)
    if trimmed ~= "" then
      local path = to_local_path(trimmed)
      if path and util.file_exists(path) and not util.is_dir(path) then
        paths[#paths + 1] = path
      else
        return false
      end
    end
  end
  if #paths == 0 then
    return false
  end
  for _, path in ipairs(paths) do
    if not is_asset(path) then
      return false
    end
  end
  local root = util.normalize(index.find_root())
  local note_path = vim.api.nvim_buf_get_name(0)
  local parts = {}
  for _, path in ipairs(paths) do
    local target = prepare_asset(path)
    if target then
      parts[#parts + 1] = M.markup_for(target, root, nil, note_path)
    end
  end
  if #parts == 0 then
    return false
  end
  insert_at_cursor(table.concat(parts, "\n"))
  return true
end

local function handle_text(text)
  if type(text) ~= "string" or text == "" then
    return false
  end
  local trimmed = util.trim(text)
  if url_resolver.is_http_url(trimmed) then
    if config.get().paste_remote_assets ~= false and resource_extension(trimmed) then
      local bufnr, row, col, winid = current_position()
      handle_media_url(trimmed, { bufnr = bufnr, row = row, col = col }, {
        winid = winid,
        mode = vim.fn.mode():sub(1, 1) == "i" and "i" or nil,
      })
      return true
    end
    handle_url(trimmed)
    return true
  end
  if handle_paths(text) then
    return true
  end
  insert_at_cursor(text)
  return true
end

local function clipboard_text()
  for _, reg in ipairs({ "+", "*" }) do
    local ok, value = pcall(vim.fn.getreg, reg)
    if ok and type(value) == "string" and value ~= "" then
      return value
    end
  end
  if vim.fn.has("clipboard") == 0 then
    local ok, value = pcall(vim.fn.getreg, '"')
    if ok and type(value) == "string" then
      return value
    end
  end
  return ""
end

local function mime_ext(mime)
  mime = tostring(mime or ""):lower()
  if mime:find("png", 1, true) then
    return "png"
  elseif mime:find("jpeg", 1, true) or mime:find("jpg", 1, true) then
    return "jpg"
  elseif mime:find("gif", 1, true) then
    return "gif"
  elseif mime:find("webp", 1, true) then
    return "webp"
  elseif mime:find("bmp", 1, true) then
    return "bmp"
  elseif mime:find("svg", 1, true) then
    return "svg"
  end
  return nil
end

local function save_image_bytes(dir, ext, data)
  if type(data) ~= "string" or data == "" then
    return false
  end
  vim.fn.mkdir(dir, "p")
  local target = unique_path(dir, "pasted-image-" .. os.date("%Y%m%d-%H%M%S") .. "." .. ext)
  if not write_binary(target, data) then
    return false
  end
  return target
end

local function windows_clipboard_image(path, callback)
  local ps = vim.fn.executable("powershell") == 1 and "powershell"
    or (vim.fn.executable("pwsh") == 1 and "pwsh" or nil)
  if not ps then
    vim.schedule(function()
      callback(false)
    end)
    return
  end
  local quoted = path:gsub("'", "''")
  local script = "Add-Type -AssemblyName System.Windows.Forms;"
    .. "Add-Type -AssemblyName System.Drawing;"
    .. "$img=[System.Windows.Forms.Clipboard]::GetImage();"
    .. "if($img -ne $null){$img.Save('" .. quoted .. "',[System.Drawing.Imaging.ImageFormat]::Png);exit 0}"
    .. "else{exit 1}"
  vim.system({ ps, "-NoProfile", "-STA", "-Command", script }, { text = false, timeout = 8000 }, function(result)
    vim.schedule(function()
      callback(result.code == 0 and util.file_exists(path))
    end)
  end)
end

local function linux_clipboard_image(dir, callback)
  local function read_mime(cmd, list_args, read_args, done)
    local list_cmd = { cmd }
    for _, value in ipairs(list_args) do
      list_cmd[#list_cmd + 1] = value
    end
    vim.system(list_cmd, { text = true, timeout = 3000 }, function(result)
      vim.schedule(function()
        local mime
        for line in tostring(result.stdout or ""):gmatch("[^\r\n]+") do
          local lower = line:lower()
          if lower:find("image/", 1, true) and mime_ext(line) then
            mime = util.trim(line)
            break
          end
        end
        local ext = mime_ext(mime)
        if not mime or not ext then
          done(false)
          return
        end
        local read_cmd = { cmd }
        for _, value in ipairs(read_args) do
          read_cmd[#read_cmd + 1] = value == "$MIME" and mime or value
        end
        vim.system(read_cmd, { text = false, timeout = 5000 }, function(res)
          vim.schedule(function()
            if res.code ~= 0 then
              done(false)
              return
            end
            done(save_image_bytes(dir, ext, res.stdout) or false)
          end)
        end)
      end)
    end)
  end

  local wl = vim.fn.executable("wl-paste") == 1 and "wl-paste" or nil
  local xclip = vim.fn.executable("xclip") == 1 and "xclip" or nil

  local function try_xclip()
    if not xclip then
      callback(false)
      return
    end
    read_mime("xclip", { "-selection", "clipboard", "-t", "TARGETS", "-o" }, {
      "-selection", "clipboard", "-t", "$MIME", "-o",
    }, callback)
  end

  if wl then
    vim.system({ wl, "--list-types" }, { text = true, timeout = 3000 }, function(result)
      vim.schedule(function()
        local mime
        for line in tostring(result.stdout or ""):gmatch("[^\r\n]+") do
          local lower = line:lower()
          if lower:find("image/", 1, true) and mime_ext(line) then
            mime = util.trim(line)
            break
          end
        end
        local ext = mime_ext(mime)
        if not mime or not ext then
          try_xclip()
          return
        end
        vim.system({ wl, "--type", mime, "--no-newline" }, { text = false, timeout = 5000 }, function(res)
          vim.schedule(function()
            if res.code ~= 0 then
              try_xclip()
              return
            end
            local saved = save_image_bytes(dir, ext, res.stdout)
            if saved then
              callback(saved)
            else
              try_xclip()
            end
          end)
        end)
      end)
    end)
    return
  end
  try_xclip()
end

--- Read an image from the system clipboard and save it to `assets_dir`.
--- Calls `callback(path_or_false)` asynchronously.
function M.clipboard_image(callback)
  local root = util.normalize(index.find_root())
  local dir = M.assets_dir(root)
  vim.fn.mkdir(dir, "p")
  if vim.fn.has("win32") == 1 then
    local target = unique_path(dir, "pasted-image-" .. os.date("%Y%m%d-%H%M%S") .. ".png")
    windows_clipboard_image(target, function(ok)
      local stat = ok and uv.fs_stat(target) or nil
      if stat and stat.size > 0 then
        callback(target)
      else
        if util.file_exists(target) then
          pcall(uv.fs_unlink, target)
        end
        callback(false)
      end
    end)
  elseif vim.fn.has("mac") == 1 then
    local pngpaste = vim.fn.executable("pngpaste") == 1 and "pngpaste" or nil
    if not pngpaste then
      vim.schedule(function()
        callback(false)
      end)
      return
    end
    vim.system({ pngpaste, "-" }, { text = false, timeout = 5000 }, function(result)
      vim.schedule(function()
        if result.code ~= 0 then
          callback(false)
          return
        end
        callback(save_image_bytes(dir, "png", result.stdout) or false)
      end)
    end)
  else
    linux_clipboard_image(dir, callback)
  end
end

--- Paste command entry point. `content` may be supplied explicitly (useful
--- from Lua and tests); otherwise the system clipboard is used.
function M.paste(content)
  if type(content) == "string" and content ~= "" then
    handle_text(content)
    return
  end

  local text = clipboard_text()
  if text ~= "" then
    handle_text(text)
    return
  end

  if config.get().paste_clipboard_image == false then
    util.notify("Clipboard is empty", "INFO")
    return
  end

  local bufnr, row, col, winid = current_position()
  local start_mode = vim.fn.mode():sub(1, 1) == "i" and "i" or nil
  local root = util.normalize(index.find_root())
  M.clipboard_image(function(path)
    if not path then
      util.notify("Clipboard has no text or image", "INFO")
      return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
      return
    end
    local note_path = vim.api.nvim_buf_get_name(bufnr)
    local target = prepare_asset(path)
    if not target then
      util.notify("Cannot save clipboard image to the resources directory", "WARN")
      return
    end
    local markup = M.markup_for(target, root, nil, note_path)
    insert_text_at(bufnr, row, col, markup, { winid = winid, mode = start_mode })
  end)
end

return M
