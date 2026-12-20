local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local fnamemodify = vim.fn.fnamemodify
local uv = vim.uv or vim.loop

local cache = nil

-- Normalize a value into a stable, case-insensitive lookup key.
local function key(value)
  return util.trim(value or ""):lower():gsub("\\", "/")
end

M.key = key

local function unquote(value)
  local v = util.trim(value)
  if v:match("^'.*'$") or v:match('^".*"$') then
    return v:sub(2, -2)
  end
  return v
end

local function split_lines(content)
  return util.split_lines(content)
end

-- Whether a path (relative to the workspace root) should be skipped.
local function excluded(rel)
  local normalized = rel:gsub("\\", "/")
  for _, pattern in ipairs(config.get().exclude_dirs or {}) do
    local ex = pattern:gsub("\\", "/")
    if normalized == ex
      or normalized:sub(1, #ex + 1) == ex .. "/"
      or normalized:find("/" .. ex .. "/", 1, true) then
      return true
    end
  end
  for segment in normalized:gmatch("[^/]+") do
    if segment:sub(1, 1) == "." and segment ~= ".." then
      return true
    end
  end
  return false
end

-- Whether a directory is a usable root without explicit Foam markers: it has
-- no visible entries (hidden files/dirs such as .git are ignored), or its only
-- visible entry is a README. This lets blank-slate folders become workspaces.
local function is_minimal_root(dir)
  local ok, iterator = pcall(vim.fs.dir, dir)
  if not ok then
    return false
  end
  for name in iterator do
    if name:sub(1, 1) ~= "." and name:lower() ~= "readme.md" then
      return false
    end
  end
  return true
end

function M.find_root()
  local cfg = config.get()
  if cfg.root then
    return util.normalize(cfg.root)
  end

  local starts = { vim.fn.getcwd() }
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" then
    table.insert(starts, 1, vim.fn.fnamemodify(name, ":h"))
  end

  -- Explicit Foam markers take priority over minimal folders, so a fresh note
  -- folder nested in a real vault does not shadow the vault's root.
  for _, start in ipairs(starts) do
    local dir = util.normalize(start)
    for _ = 1, 24 do
      if util.is_dir(util.join(dir, ".foam")) then
        return dir
      end
      if util.file_exists(util.join(dir, "README.md")) and util.is_dir(util.join(dir, "notes")) then
        return dir
      end
      if util.is_dir(util.join(dir, ".git")) and util.is_dir(util.join(dir, "notes")) then
        return dir
      end
      local parent = util.normalize(vim.fn.fnamemodify(dir, ":h"))
      if parent == dir then
        break
      end
      dir = parent
    end
  end

  -- Empty folders and folders with only a README are valid workspaces.
  for _, start in ipairs(starts) do
    local dir = util.normalize(start)
    if is_minimal_root(dir) then
      return dir
    end
  end

  return util.normalize(vim.fn.getcwd())
end

local function list_files(root)
  local files = {}
  local extensions = config.get().notes_extensions

  local function walk(dir)
    local ok, iterator = pcall(vim.fs.dir, dir)
    if not ok then
      return
    end
    for name, kind in iterator do
      local full = util.join(dir, name)
      local rel = util.relpath(full, root)
      if not excluded(rel) then
        if kind == "directory" then
          walk(full)
        elseif kind == "file" and util.has_ext(name, extensions) then
          files[#files + 1] = full
        end
      end
    end
  end

  walk(root)
  table.sort(files)
  return files
end

-- Parse a YAML-ish frontmatter block into a flat table. Nested keys under
-- `foam_template` are flattened as `foam_template.<key>`.
function M.parse_frontmatter(content)
  local result = {}
  local text = tostring(content or ""):gsub("\r\n", "\n")
  if text:sub(1, 4) ~= "---\n" then
    return result
  end

  local _, finish = text:find("\n---\n", 4, true)
  if not finish then
    return result
  end

  local block = text:sub(5, finish - 1)
  local in_template = false
  for _, line in ipairs(split_lines(block)) do
    local indent = line:match("^(%s*)") or ""
    local k, raw = line:match("^%s*([%w_%-]+)%s*:%s*(.-)%s*$")
    if k then
      local value = unquote(raw)
      if k == "foam_template" and value == "" then
        in_template = true
      elseif #indent > 0 and in_template then
        result["foam_template." .. k] = value
      else
        in_template = false
        result[k] = value
      end
    end
  end
  return result
end

local function parse_tags(value)
  local tags = {}
  local text = util.trim(value)
  if text == "" or text:lower() == "none" or text == "[]" then
    return tags
  end
  text = text:gsub("^%[", ""):gsub("%]$", "")
  for tag in text:gmatch("[^,%s]+") do
    tags[#tags + 1] = tag
  end
  return tags
end

local function parse_definitions(lines)
  local definitions = {}
  for lnum, line in ipairs(lines) do
    local label, rest = line:match("^%s*%[([^%]]+)%]%s*:%s*(.-)%s*$")
    if label and rest then
      local target
      if rest:sub(1, 1) == "<" then
        local close = rest:find(">", 2, true)
        if close then
          target = rest:sub(2, close - 1)
        end
      else
        target = rest:match("^(%S+)")
      end
      if target then
        local title = rest:match('"([^"]*)"%s*$') or label
        definitions[#definitions + 1] = {
          label = label,
          title = title,
          target = target,
          lnum = lnum,
          text = line,
        }
      end
    end
  end
  return definitions
end

-- Split a wiki-link body into its base, alias, heading, and block parts.
local function parse_link(raw)
  local main, alias = raw, nil
  local pipe = raw:find("|", 1, true)
  if pipe then
    main = raw:sub(1, pipe - 1)
    alias = raw:sub(pipe + 1)
  end
  local base = main:match("^([^#^]+)") or ""
  local rest = main:sub(#base + 1)
  return {
    raw = raw,
    base = util.trim(base),
    alias = alias,
    heading = rest:match("#([^#^]+)"),
    block = rest:match("%^([^#^]+)"),
  }
end

M.parse_link = parse_link

local function parse_links(lines)
  local links = {}
  for lnum, line in ipairs(lines) do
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
      local raw = line:sub(open_end + 1, close_start - 1)
      links[#links + 1] = {
        raw = raw,
        lnum = lnum,
        start_col = start_index,
        end_col = close_start + 1,
        parts = parse_link(raw),
        text = line,
      }
      pos = close_start + 2
    end
  end
  return links
end

local function add_alias(map, k, entry)
  if not k or k == "" then
    return
  end
  if not map[k] then
    map[k] = entry
  end
end

local function resolve_path_candidate(target, source_dir, root, index, source_entry)
  -- External/absolute URLs cannot resolve to workspace notes; avoid probing
  -- the filesystem for every definition on every index refresh.
  if target:match("^%a[%w+.-]+:") or target:sub(1, 2) == "//" then
    return nil
  end
  local decoded = util.trim(util.uri_decode(target))
  local path_part = decoded:match("^(.-)[#^].*$") or decoded
  local has_fragment = path_part ~= decoded
  if path_part == "" and has_fragment and source_entry then
    return source_entry
  end
  if path_part == "" then
    return nil
  end
  local candidates = {}

  if path_part:match("^%a:[\\/]") or path_part:sub(1, 1) == "/" then
    table.insert(candidates, util.normalize(path_part))
  else
    table.insert(candidates, util.join(root, path_part))
    table.insert(candidates, util.join(source_dir, path_part))
    table.insert(candidates, util.join(root, path_part .. ".md"))
  end

  for _, path in ipairs(candidates) do
    local found = index.by_path[key(path)]
    if found then
      return found
    end
    if util.file_exists(path) then
      return {
        path = util.normalize(path),
        rel = util.relpath(path, root),
        title = fnamemodify(path, ":t:r"),
        stem = fnamemodify(path, ":t:r"),
      }
    end
  end

  for _, entry in ipairs(index.entries) do
    if key(entry.rel) == key(path_part) or key(entry.path) == key(path_part) then
      return entry
    end
  end

  return nil
end

-- Resolve a wiki link to a note entry. Definitions and aliases are matched
-- exactly; otherwise a prefix match over titles and relative paths is used.
function M.resolve_link(raw, source, index)
  index = index or M.build()
  local parts = type(raw) == "table" and raw or parse_link(tostring(raw or ""))
  local base = key(parts.base)
  if base == "" then
    if source and (parts.heading or parts.block) then
      return source, parts
    end
    return nil, parts
  end

  if index.def_map[base] then
    return index.def_map[base], parts
  end
  if index.alias_map[base] then
    return index.alias_map[base], parts
  end

  for _, entry in ipairs(index.entries) do
    -- Precomputed lookup keys avoid re-deriving them (each key() allocates
    -- several strings) for every link against every entry.
    local title = entry._title_key or key(entry.title or entry.stem)
    local rel = entry._rel_key or key(entry.rel)
    local norext = entry._rel_norext_key or key(util.strip_ext(entry.rel))
    if title:sub(1, #base) == base
      or rel:sub(1, #base) == base
      or norext:sub(1, #base) == base then
      return entry, parts
    end
  end

  return nil, parts
end

local function sort_entries(entries)
  table.sort(entries, function(a, b)
    return a.path < b.path
  end)
end

local function make_entry(path, content, lines, root)
  local normalized_path = util.normalize(path)
  content = tostring(content or ""):gsub("\r\n", "\n")
  lines = lines or split_lines(content)
  local rel = util.relpath(normalized_path, root)
  local frontmatter = M.parse_frontmatter(content)
  local stem = fnamemodify(normalized_path, ":t:r")
  local base_title = frontmatter.title or stem
  return {
    path = normalized_path,
    rel = rel,
    title = base_title,
    _base_title = base_title,
    stem = stem,
    tags = parse_tags(frontmatter.tags),
    frontmatter = frontmatter,
    lines = lines,
    definitions = parse_definitions(lines),
    links = parse_links(lines),
    -- Precompute the case-insensitive lookup keys once per entry instead of
    -- re-deriving them on every save/resolution pass.
    _path_key = key(normalized_path),
    _title_key = key(base_title),
    _stem_key = key(stem),
    _rel_key = key(rel),
    _rel_norext_key = key(util.strip_ext(rel)),
  }
end

local function rebuild_relations(index)
  local entries = index.entries
  index.by_path = {}
  index.def_map = {}
  index.alias_map = {}
  index.backlinks = {}
  index.unresolved = {}
  index.edges = {}

  for _, entry in ipairs(entries) do
    entry.title = entry._base_title or entry.title or entry.stem
    entry._title_key = key(entry.title)
    entry._stem_key = entry._stem_key or key(entry.stem)
    entry._rel_key = entry._rel_key or key(entry.rel)
    entry._rel_norext_key = entry._rel_norext_key or key(util.strip_ext(entry.rel))
    index.by_path[entry._path_key] = entry
    for _, definition in ipairs(entry.definitions) do
      definition.entry = nil
    end
  end

  -- Resolve reference definitions first so their labels take precedence.
  local root = index.root
  for _, entry in ipairs(entries) do
    local source_dir = fnamemodify(entry.path, ":h")
    for _, definition in ipairs(entry.definitions) do
      local target = resolve_path_candidate(definition.target, source_dir, root, index, entry)
      definition.entry = target
      if target then
        local label_key = key(definition.label)
        if not index.def_map[label_key] then
          index.def_map[label_key] = target
        end
        if not target.title or target.title == target.stem then
          target.title = definition.label
        end
        add_alias(index.alias_map, label_key, target)
      else
        index.unresolved[#index.unresolved + 1] = {
          source = entry,
          lnum = definition.lnum,
          raw = definition.label,
          kind = "definition",
          text = definition.text,
        }
      end
    end
  end

  -- Expose titles, stems, and relative paths as resolvable aliases.
  for _, entry in ipairs(entries) do
    add_alias(index.alias_map, entry._title_key, entry)
    add_alias(index.alias_map, entry._stem_key, entry)
    add_alias(index.alias_map, entry._rel_norext_key, entry)
    add_alias(index.alias_map, entry._rel_key, entry)
  end

  -- Build backlinks and edges, and collect unresolved wiki links.
  local seen_edges = {}
  for _, entry in ipairs(entries) do
    local entry_key = entry._path_key
    for _, link in ipairs(entry.links) do
      local target = M.resolve_link(link.raw, entry, index)
      if target then
        local target_key = target._path_key or key(target.path)
        local backlinks = index.backlinks[target_key]
        if not backlinks then
          backlinks = {}
          index.backlinks[target_key] = backlinks
        end
        backlinks[#backlinks + 1] = {
          source = entry,
          lnum = link.lnum,
          raw = link.raw,
          text = link.text,
        }

        local edge_key = entry_key .. "\0" .. target_key
        if entry_key ~= target_key and not seen_edges[edge_key] then
          seen_edges[edge_key] = true
          index.edges[#index.edges + 1] = {
            from = entry,
            to = target,
            raw = link.raw,
            lnum = link.lnum,
          }
        end
      else
        index.unresolved[#index.unresolved + 1] = {
          source = entry,
          lnum = link.lnum,
          raw = link.raw,
          kind = "link",
          text = link.text,
        }
      end
    end
  end
end

function M.build(force)
  if cache and not force then
    return cache
  end

  local root = M.find_root()
  local entries = {}
  -- Scan every note once and keep only the parsed entry in memory; the raw
  -- content string is discarded after parsing to reduce memory pressure.
  for _, path in ipairs(list_files(root)) do
    local content = util.read_file(path) or ""
    entries[#entries + 1] = make_entry(path, content, nil, root)
  end

  cache = {
    root = root,
    entries = entries,
    by_path = {},
    def_map = {},
    alias_map = {},
    backlinks = {},
    unresolved = {},
    edges = {},
  }
  rebuild_relations(cache)
  return cache
end

function M.invalidate()
  cache = nil
end

-- Cached index without triggering a disk scan. Consumers that have an
-- incremental update path can reuse it when another feature already built it.
function M.cached()
  return cache
end

-- Update the cached index from in-memory buffer content (no disk I/O). Only
-- updates an existing cache; when none exists the caller leaves it lazy.
function M.upsert_buffer(bufnr)
  if not cache then
    return false
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return true
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local content = table.concat(lines, "\n")
  return M.upsert_path(path, content, lines)
end

function M.upsert_path(path, content, lines)
  if not cache then
    return false
  end
  local normalized_path = util.normalize(path)
  local root = cache.root
  local prefix = root:gsub("/+$", "") .. "/"
  if normalized_path:lower():sub(1, #prefix) ~= prefix:lower() then
    return true
  end
  if not util.has_ext(normalized_path, config.get().notes_extensions) then
    return true
  end

  local entry = make_entry(normalized_path, content, lines, root)
  local replaced = false
  for i, existing in ipairs(cache.entries) do
    if existing._path_key == entry._path_key then
      cache.entries[i] = entry
      replaced = true
      break
    end
  end
  if not replaced then
    cache.entries[#cache.entries + 1] = entry
    sort_entries(cache.entries)
  end
  rebuild_relations(cache)
  return true
end

function M.entry_for_buf(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr or 0)
  if path == "" then
    return nil
  end
  return M.build().by_path[key(path)]
end

local function replace_plain(text, old, new)
  if old == "" then
    return text
  end
  local safe_new = tostring(new):gsub("%%", "%%%%")
  return text:gsub(util.escape(old), safe_new)
end

-- Replace a definition destination only where it appears as a URL token, so
-- short extensionless paths (e.g. `B`) cannot clobber prose elsewhere.
local function replace_url_token(text, old, new)
  if not old or old == "" then
    return text
  end
  local escaped = util.escape(old)
  local safe_new = tostring(new):gsub("%%", "%%%%")
  text = text:gsub("<" .. escaped .. ">", "<" .. safe_new .. ">")
  text = text:gsub("(%]:%s*)" .. escaped .. "([#%s\"']?)", "%1" .. safe_new .. "%2")
  return text
end

-- Rename `entry` to `new_name` (extension preserved), rewriting wiki links and
-- reference definitions across the workspace, then moving the file on disk.
-- Returns the new absolute path, or nil plus an error message. Shared by the
-- `:FoamRename` command and the LSP `textDocument/rename` handler.
function M.rename_entry(entry, new_name)
  new_name = util.trim(new_name)
  if new_name == "" then
    return nil, "empty name"
  end

  local extension = entry.path:match("%.(%w+)$") or "md"
  local new_base = util.strip_ext(new_name)
  local new_file = new_base .. "." .. extension
  local dir = fnamemodify(entry.path, ":h")
  local new_path = util.join(dir, new_file)
  if util.file_exists(new_path) then
    return nil, "target already exists: " .. new_path
  end

  local idx = M.build()
  local new_rel = util.relpath(new_path, idx.root)
  local old_keys = {
    entry.title,
    entry.stem,
    util.strip_ext(entry.rel),
  }
  local old_rel = entry.rel
  local old_rel_encoded = util.uri_encode(old_rel)
  local new_rel_encoded = util.uri_encode(new_rel)
  local notes_extensions = config.get().notes_extensions
  local updates = {}

  for _, other in ipairs(idx.entries) do
    local content = table.concat(other.lines, "\n")
    local changed = content
    for _, old in ipairs(old_keys) do
      if old and old ~= "" then
        changed = replace_plain(changed, "[[" .. old .. "]]", "[[" .. new_base .. "]]")
        changed = replace_plain(changed, "[" .. old .. "]:", "[" .. new_base .. "]:")
      end
    end
    changed = replace_plain(changed, "<" .. old_rel_encoded .. ">", "<" .. new_rel_encoded .. ">")
    changed = replace_plain(changed, old_rel, new_rel)

    -- Generated definitions are relative to the note that contains them.
    local other_dir = fnamemodify(other.path, ":h")
    local old_from_other = util.relative_path(entry.path, other_dir)
    local new_from_other = util.relative_path(new_path, other_dir)
    if old_from_other ~= old_rel or new_from_other ~= new_rel then
      local old_encoded = util.uri_encode(old_from_other)
      local new_encoded = util.uri_encode(new_from_other)
      changed = replace_plain(changed, "<" .. old_encoded .. ">", "<" .. new_encoded .. ">")
      changed = replace_url_token(changed, old_encoded, new_encoded)
      changed = replace_url_token(changed, old_from_other, new_from_other)
      if util.has_ext(old_from_other, notes_extensions)
        and util.has_ext(new_from_other, notes_extensions) then
        local old_noext = util.strip_ext(old_from_other)
        local new_noext = util.strip_ext(new_from_other)
        changed = replace_url_token(changed, old_noext, new_noext)
      end
    end
    if changed ~= content then
      util.write_file(other.path, changed)
      updates[other._path_key or key(other.path)] = changed
    end
  end

  local renamed_content = updates[entry._path_key or key(entry.path)]
    or table.concat(entry.lines, "\n")
  local ok, err = uv.fs_rename(entry.path, new_path)
  if not ok then
    return nil, err or "rename failed"
  end

  -- Refresh the cached index in memory instead of forcing a full workspace
  -- re-read on the next consumer.
  if cache == idx then
    local old_path_key = entry._path_key or key(entry.path)
    local new_entries = {}
    for _, existing in ipairs(idx.entries) do
      if existing._path_key ~= old_path_key then
        local updated = updates[existing._path_key]
        if updated then
          new_entries[#new_entries + 1] = make_entry(existing.path, updated, nil, idx.root)
        else
          new_entries[#new_entries + 1] = existing
        end
      end
    end
    new_entries[#new_entries + 1] = make_entry(new_path, renamed_content, nil, idx.root)
    sort_entries(new_entries)
    idx.entries = new_entries
    rebuild_relations(idx)
  else
    M.invalidate()
  end
  return new_path, nil
end

return M
