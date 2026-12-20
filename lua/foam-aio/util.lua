local M = {}

-- Hoisted once: `vim.uv or vim.loop` used to be re-evaluated inside a closure
-- on every call, allocating a new function each time.
local uv = vim.uv or vim.loop

-- Normalize a path for consistent comparisons (forward slashes, etc.).
function M.normalize(path)
  path = tostring(path or "")
  if vim.fs and vim.fs.normalize then
    return vim.fs.normalize(path)
  end
  return path:gsub("\\", "/")
end

-- Join path segments into a single normalized path.
function M.join(base, ...)
  local out = M.normalize(base)
  for _, part in ipairs({ ... }) do
    if part and part ~= "" then
      if vim.fs and vim.fs.joinpath then
        out = vim.fs.joinpath(out, part)
      else
        out = out .. "/" .. tostring(part)
      end
    end
  end
  return M.normalize(out)
end

-- Return `path` relative to `root` when `path` lives under `root`.
-- Otherwise return `path` with any leading slashes removed.
function M.relpath(path, root)
  local p = M.normalize(path):gsub("/+$", "")
  local r = M.normalize(root):gsub("/+$", "")
  if p:lower():sub(1, #r) == r:lower() then
    return p:sub(#r + 1):gsub("^/+", "")
  end
  return p:gsub("^/+", "")
end

-- Return `target` relative to the directory `from_dir`, using forward slashes
-- and case-insensitive comparison for the common path prefix.
function M.relative_path(target, from_dir)
  local function segments(path)
    local result = {}
    for part in M.normalize(path):gsub("\\", "/"):gmatch("[^/]+") do
      result[#result + 1] = part
    end
    return result
  end

  local to, from = segments(target), segments(from_dir)
  if to[1] and from[1] and to[1]:lower() ~= from[1]:lower()
    and to[1]:match("^%a:$") and from[1]:match("^%a:$") then
    return M.normalize(target)
  end
  local common = 0
  while common < #to and common < #from
    and to[common + 1]:lower() == from[common + 1]:lower() do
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

-- GitHub-style heading anchor without duplicate handling.
function M.heading_slug(text)
  local s = tostring(text or "")
  s = s:gsub("<[^>]->", "")
  s = s:gsub("%[([^%]]*)%]%b()", "%1")
  s = s:gsub("[`%*~]", "")
  s = s:lower()
  local out = {}
  for i = 1, #s do
    local byte = s:byte(i)
    if byte >= 128 then
      out[#out + 1] = string.char(byte)
    elseif (byte >= 48 and byte <= 57)
      or (byte >= 97 and byte <= 122)
      or byte == 45 or byte == 95 then
      out[#out + 1] = string.char(byte)
    elseif byte == 32 or byte == 9 or byte == 10 or byte == 13 then
      out[#out + 1] = " "
    end
  end
  local slug = table.concat(out):gsub("%s+", "-")
  return slug
end

-- Trim surrounding whitespace.
function M.trim(s)
  return tostring(s or ""):match("^%s*(.-)%s*$")
end

-- Escape a literal string for use as a Lua pattern.
function M.escape(s)
  return tostring(s or ""):gsub("([^%w])", "%%%1")
end

-- Escape text for use inside a Markdown link label or image alt (`[...]`).
function M.escape_markdown_label(value)
  local s = tostring(value or "")
  s = s:gsub("\\", "\\\\")
  s = s:gsub("%[", "\\[")
  s = s:gsub("%]", "\\]")
  s = s:gsub("[\r\n]+", " ")
  return s
end

-- Escape text for use inside a double-quoted Markdown title.
function M.escape_md_quote(value)
  local s = tostring(value or "")
  s = s:gsub("\\", "\\\\")
  s = s:gsub('"', '\\"')
  s = s:gsub("[\r\n]+", " ")
  return s
end

-- Escape text for use inside an HTML attribute value.
function M.escape_html_attr(value)
  local s = tostring(value or "")
  s = s:gsub("&", "&amp;")
  s = s:gsub('"', "&quot;")
  s = s:gsub("<", "&lt;")
  s = s:gsub(">", "&gt;")
  return s
end

-- Decode percent-encoded UTF-8 sequences.
function M.uri_decode(s)
  return tostring(s or ""):gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
end

-- Percent-encode a path while keeping URL-safe characters intact.
function M.uri_encode(s)
  return tostring(s or ""):gsub("([^A-Za-z0-9%-._~/])", function(c)
    return string.format("%%%02X", c:byte())
  end)
end

function M.file_exists(path)
  return uv.fs_stat(M.normalize(path)) ~= nil
end

function M.is_dir(path)
  local stat = uv.fs_stat(M.normalize(path))
  return stat ~= nil and stat.type == "directory"
end

function M.read_file(path)
  local f = io.open(M.normalize(path), "r")
  if not f then
    return nil
  end
  local content = f:read("*a")
  f:close()
  return content
end

function M.write_file(path, content)
  local normalized = M.normalize(path)
  local parent = vim.fn.fnamemodify(normalized, ":h")
  if parent ~= "" and parent ~= normalized then
    vim.fn.mkdir(parent, "p")
  end
  local f = io.open(normalized, "w")
  if not f then
    error("Cannot write file: " .. normalized)
  end
  f:write(content)
  f:close()
end

-- Whether a file name ends with one of the given extensions.
function M.has_ext(name, extensions)
  local lower = name:lower()
  for _, ext in ipairs(extensions or { "md", "markdown" }) do
    if lower:match("%." .. ext:lower() .. "$") then
      return true
    end
  end
  return false
end

-- Remove the last file extension from a name.
function M.strip_ext(name)
  return tostring(name or ""):gsub("%.[^.]+$", "")
end

-- Split on a single separator using a plain find loop. This produces the same
-- result as `vim.split(text, sep, { plain = true })` but avoids the capture
-- tables vim.split builds internally, which matters on the index/preview hot
-- paths where every note is split on load.
function M.split_lines(text, sep)
  sep = sep or "\n"
  local s = tostring(text or "")
  local out = {}
  local start = 1
  local sep_len = #sep
  while true do
    local pos = s:find(sep, start, true)
    if not pos then
      out[#out + 1] = s:sub(start)
      break
    end
    out[#out + 1] = s:sub(start, pos - 1)
    start = pos + sep_len
  end
  return out
end

function M.notify(message, level)
  local levels = vim.log.levels or { INFO = 2, WARN = 3, ERROR = 4 }
  local resolved = type(level) == "number" and level
    or levels[level or "INFO"]
    or levels.INFO
  vim.notify(message, resolved, { title = "foam-aio" })
end

-- Populate the quickfix list in one call instead of appending per item.
function M.qf_list(items, title)
  if #items == 0 then
    M.notify("No matches", "INFO")
    return
  end
  vim.fn.setqflist({}, "r", { title = title, items = items })
  vim.cmd("copen")
end

-- Open a URL (or local file path) in the system viewer/browser.
function M.open_url(url)
  if vim.ui and vim.ui.open then
    vim.ui.open(url)
    return
  end
  if vim.fn.has("win32") == 1 then
    vim.fn.jobstart({ "cmd", "/c", "start", "", url }, { detach = true })
  elseif vim.fn.has("mac") == 1 then
    vim.fn.jobstart({ "open", url }, { detach = true })
  else
    vim.fn.jobstart({ "xdg-open", url }, { detach = true })
  end
end

return M
