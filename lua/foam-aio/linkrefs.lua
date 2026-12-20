local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")

local M = {}

local function normalize_mode(value)
  if type(value) ~= "string" then
    return nil
  end
  local lower = util.trim(value):lower()
  if lower == "off" then
    return "off"
  elseif lower == "none" then
    return "none"
  elseif lower == "withextensions" or lower == "with_extensions" then
    return "withExtensions"
  elseif lower == "withoutextensions" or lower == "without_extensions" then
    return "withoutExtensions"
  end
  return nil
end

-- Resolve the active link reference definitions mode. `link_definitions` is
-- the canonical option; Foam-style aliases are accepted for convenience.
function M.mode()
  local cfg = config.get()
  local value = cfg.link_definitions
  if type(cfg.edit) == "table" then
    value = cfg.edit.link_reference_definitions
      or cfg.edit.linkReferenceDefinitions
      or cfg.edit.link_definitions
      or value
  end
  if type(cfg.foam) == "table" and type(cfg.foam.edit) == "table" then
    value = cfg.foam.edit.linkReferenceDefinitions
      or cfg.foam.edit.link_reference_definitions
      or value
  end
  value = cfg["foam.edit.linkReferenceDefinitions"] or value
  return normalize_mode(value) or "off"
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

-- Iterate active (non-frontmatter, non-fenced) lines and call `fn(lnum, line)`.
local function scan_active_lines(lines, fn)
  local start = frontmatter_end(lines) + 1
  local fence_char, fence_len = nil, 0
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
        fn(i, line)
      end
    end
  end
end

local function parse_title(text)
  text = util.trim(text)
  if text == "" then
    return nil, false
  end
  local title = text:match('^"(.*)"$')
    or text:match("^'(.*)'$")
    or text:match("^%((.*)%)$")
  if title then
    return title, true
  end
  return nil, false
end

local function parse_definition_at(lines, lnum)
  local line = lines[lnum]
  local label, rest = line:match("^%s*%[([^%]]+)%]:%s*(.-)%s*$")
  if not label then
    return nil
  end
  local url, remainder
  if rest:sub(1, 1) == "<" then
    local close = rest:find(">", 2, true)
    if not close then
      return nil
    end
    url = rest:sub(2, close - 1)
    remainder = util.trim(rest:sub(close + 1))
  else
    url, remainder = rest:match("^(%S+)%s*(.*)$")
    if not url then
      return nil
    end
  end

  local title, has_title = parse_title(remainder)
  local finish = lnum
  if not has_title and remainder == "" and lines[lnum + 1] then
    local next_title, has_next = parse_title(lines[lnum + 1])
    if has_next and lines[lnum + 1]:match("^%s+") then
      title, has_title = next_title, true
      finish = lnum + 1
    end
  end

  return {
    label = label,
    url = url,
    title = title,
    has_title = has_title,
    start_line = lnum,
    finish_line = finish,
  }
end

local function parse_definitions(lines)
  local definitions = {}
  local def_lines = {}
  scan_active_lines(lines, function(lnum, _)
    if not def_lines[lnum] then
      local def = parse_definition_at(lines, lnum)
      if def then
        definitions[#definitions + 1] = def
        for i = def.start_line, def.finish_line do
          def_lines[i] = true
        end
      end
    end
  end)
  return definitions, def_lines
end

local function extract_wikilinks(lines)
  local links = {}
  local seen = {}
  scan_active_lines(lines, function(_, line)
    local clean = line:gsub("`[^`]*`", " ")
    local pos = 1
    while true do
      local start_index, open_end = clean:find("[[", pos, true)
      if not start_index then
        break
      end
      local close_start = clean:find("]]", open_end + 1, true)
      if not close_start then
        break
      end
      local raw = clean:sub(open_end + 1, close_start - 1)
      if raw ~= "" and not seen[raw] then
        seen[raw] = true
        links[#links + 1] = {
          raw = raw,
          parts = index.parse_link(raw),
        }
      end
      pos = close_start + 2
    end
  end)
  return links
end

local function bracket_content(lines, def_lines)
  local chunks = {}
  scan_active_lines(lines, function(lnum, line)
    if not def_lines[lnum] then
      local clean = line:gsub("!?%[%[.-%]%]", " "):gsub("`[^`]*`", " ")
      chunks[#chunks + 1] = clean
    end
  end)
  return table.concat(chunks, "\n"):lower()
end

local function is_author_definition(def, content_lower)
  if def.label:sub(1, 1) == "^" then
    return true -- footnote definition
  end
  if def.url:find("://", 1, true)
    or def.url:match("^%a[%w+.-]*:") then
    return true
  end
  local needle = "[" .. def.label:lower() .. "]"
  return content_lower:find(needle, 1, true) ~= nil
end

local function encode_path(path)
  -- Encode like a URL path while preserving spaces (Foam wraps URLs
  -- containing spaces in angle brackets instead of percent-encoding them).
  return (util.uri_encode(path):gsub("%%20", " "))
end

local function relative_definition_url(target_path, source_path, include_extension, parts, root)
  local source_dir = source_path ~= "" and vim.fn.fnamemodify(source_path, ":h") or root
  local rel = util.relative_path(target_path, source_dir)
  if not include_extension then
    local ext = rel:match("%.([^./]+)$")
    if ext and util.has_ext(rel, config.get().notes_extensions) then
      rel = rel:sub(1, #rel - #ext - 1)
    end
  end
  local url = encode_path(rel)
  local fragment = parts.heading or parts.block
  if fragment and fragment ~= "" then
    url = url .. "#" .. fragment
  end
  return url
end

local function format_definition(def)
  local url = def.url
  if url:find(" ", 1, true) then
    url = "<" .. url .. ">"
  end
  local line = "[" .. def.label .. "]: " .. url
  if def.has_title and def.title then
    local title = tostring(def.title):gsub("\\", "\\\\"):gsub('"', "&quot;")
    line = line .. ' "' .. title .. '"'
  end
  return line
end

M.format_definition = format_definition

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

local function frontmatter_title(lines)
  if lines[1] ~= "---" then
    return nil
  end
  for i = 2, #lines do
    if lines[i]:match("^%-%-%-%s*$") then
      break
    end
    local value = lines[i]:match("^%s*title%s*:%s*(.-)%s*$")
    if value and value ~= "" then
      if value:match("^'.*'$") or value:match('^".*"$') then
        value = value:sub(2, -2)
      end
      return value
    end
  end
  return nil
end

local function build_updated_definitions(mode, lines, defs, def_lines, opts, wikilinks)
  local path = opts.path or ""
  local defs_by_label = {}
  for _, def in ipairs(defs) do
    if not defs_by_label[def.label] then
      defs_by_label[def.label] = def
    end
  end
  local content_lower = bracket_content(lines, def_lines)
  local author = {}
  for _, def in ipairs(defs) do
    author[def] = is_author_definition(def, content_lower)
  end
  if mode == "none" or #wikilinks == 0 then
    return {}, author, defs_by_label
  end

  local needs_index = false
  for _, link in ipairs(wikilinks) do
    local parts = link.parts
    if not (parts.base == "" and (parts.heading or parts.block)) then
      needs_index = true
      break
    end
  end
  local root = opts.root or index.find_root()
  local idx = needs_index and index.build() or index.cached()
  if idx and util.normalize(idx.root):lower() ~= util.normalize(root):lower() then
    if needs_index then
      index.invalidate()
      idx = index.build()
    else
      idx = nil
    end
  end
  local source = idx and idx.by_path[index.key(path)] or nil

  -- Resolve against the current on-disk entry when available, falling back
  -- to the buffer path/title for notes that are not indexed yet.
  local source_title = (source and source.title)
    or frontmatter_title(lines)
    or (path ~= "" and vim.fn.fnamemodify(path, ":t:r") or "Note")
  local source_stem = source and source.stem or source_title

  local function target_title(target, fallback)
    if not target then
      return fallback
    end
    if target.frontmatter and target.frontmatter.title and target.frontmatter.title ~= "" then
      return target.frontmatter.title
    end
    return target.stem or target.title or fallback
  end

  local updated = {}
  local include_extension = mode == "withExtensions"
  for _, link in ipairs(wikilinks) do
    local label = link.raw
    local existing = defs_by_label[label]
    if not (existing and author[existing]) then
      local parts = link.parts
      local self_link = parts.base == "" and (parts.heading or parts.block)
      local target
      if self_link then
        target = source or { path = path, title = source_title, stem = source_stem }
      else
        target = index.resolve_link(parts, source, idx)
        if not target then
          -- A newly saved note may not be in the on-disk index yet.
          local base_key = index.key(parts.base)
          if base_key ~= "" and (base_key == index.key(source_stem) or base_key == index.key(source_title)) then
            target = source or { path = path, title = source_title, stem = source_stem }
          end
        end
      end

      if target then
        local url
        if self_link then
          url = "#" .. (parts.heading or parts.block)
        else
          url = relative_definition_url(target.path, path, include_extension, parts, root)
        end
        local title, has_title
        if existing then
          title, has_title = existing.title, existing.has_title
        else
          title = target_title(target, label)
          has_title = true
        end
        updated[#updated + 1] = {
          label = label,
          url = url,
          title = title,
          has_title = has_title,
        }
      elseif existing then
        -- Keep an existing definition when its target cannot be resolved
        -- (matching Foam's behavior for unresolved wiki links).
        updated[#updated + 1] = {
          label = existing.label,
          url = existing.url,
          title = existing.title,
          has_title = existing.has_title,
        }
      end
    end
  end

  return updated, author, defs_by_label
end

-- Update link reference definitions for `lines`. Returns the new lines and a
-- boolean flag indicating whether anything changed.
function M.update_lines(lines, opts)
  opts = opts or {}
  local mode = opts.mode and normalize_mode(opts.mode) or M.mode()
  if mode == "off" then
    return lines, false
  end

  local defs, def_lines = parse_definitions(lines)
  local wikilinks = mode == "none" and {} or extract_wikilinks(lines)
  local updated, author = build_updated_definitions(mode, lines, defs, def_lines, opts, wikilinks)

  local remove = {}
  local removed_managed = false
  for _, def in ipairs(defs) do
    if not author[def] then
      removed_managed = true
      for i = def.start_line, def.finish_line do
        remove[i] = true
      end
    end
  end

  local body = {}
  for i, line in ipairs(lines) do
    if not remove[i] then
      body[#body + 1] = line
    end
  end

  local formatted = {}
  for _, def in ipairs(updated) do
    formatted[#formatted + 1] = format_definition(def)
  end

  if #formatted > 0 or removed_managed then
    while #body > 0 and body[#body]:match("^%s*$") do
      table.remove(body)
    end
  end
  if #formatted > 0 then
    if #body > 0 then
      body[#body + 1] = ""
    end
    for _, line in ipairs(formatted) do
      body[#body + 1] = line
    end
  end

  return body, not same_lines(lines, body)
end

local function is_markdown_buffer(bufnr)
  local cfg = config.get()
  if vim.bo[bufnr].filetype == "markdown" then
    return true
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  return name ~= "" and util.has_ext(name, cfg.notes_extensions)
end

function M.update_buffer(bufnr)
  if M.mode() == "off" then
    return false
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr)
    or vim.bo[bufnr].buftype ~= ""
    or not is_markdown_buffer(bufnr) then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local new_lines, changed = M.update_lines(lines, {
    path = vim.api.nvim_buf_get_name(bufnr),
  })
  if not changed then
    return false
  end

  local current = vim.api.nvim_get_current_buf() == bufnr
  local view = current and vim.fn.winsaveview() or nil
  pcall(vim.cmd, "silent! undojoin")
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
  if view then
    -- Keep the view anchored near the end of the file if definitions were
    -- added or removed below the cursor.
    local old_count, new_count = #lines, #new_lines
    if view.lnum > old_count then
      view.lnum = math.max(1, new_count)
    end
    if view.topline > old_count then
      view.topline = math.max(1, math.min(view.topline, new_count))
    end
    vim.fn.winrestview(view)
  end
  return true
end

return M
