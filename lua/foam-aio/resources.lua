local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")

local M = {}

local uv = vim.uv or vim.loop

---@type table<string, table>
local pending = {}
local pending_count = 0
---@type table<integer, table>
local before_save = {}
local attached = {}
---@type table<string, table>
local caches = {}
local ensured_dirs = {}

local function unused_dir_rel(cfg)
  local dir = util.trim(cfg.unused_assets_dir or "unused-assets")
  dir = util.normalize(dir):gsub("^/+", ""):gsub("/+$", "")
  if dir == "" then
    dir = "unused-assets"
  end
  return dir
end

M.unused_dir_rel = unused_dir_rel

local function excluded_rel(rel, cfg)
  if rel == "" then
    return false
  end
  local norm = util.normalize(rel):gsub("\\", "/"):gsub("^/+", "")
  local unused = unused_dir_rel(cfg)
  if norm == unused or norm:sub(1, #unused + 1) == unused .. "/" then
    return true
  end
  for _, pattern in ipairs(cfg.exclude_dirs or {}) do
    local ex = util.normalize(pattern):gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "")
    if ex ~= "" and (norm == ex
      or norm:sub(1, #ex + 1) == ex .. "/"
      or norm:find("/" .. ex .. "/", 1, true)
      or norm:sub(-#ex - 1) == "/" .. ex) then
      return true
    end
  end
  for segment in norm:gmatch("[^/]+") do
    if segment:sub(1, 1) == "." and segment ~= ".." then
      return true
    end
  end
  return false
end

local function is_asset_name(name, cfg)
  if name:sub(1, 1) == "." then
    return false
  end
  if util.has_ext(name, cfg.notes_extensions or { "md", "markdown" }) then
    return false
  end
  local ext = name:match("%.([^.]+)$")
  if not ext then
    return false
  end
  ext = ext:lower()
  for _, configured in ipairs(cfg.asset_extensions or {}) do
    local e = tostring(configured):lower():gsub("^%.", "")
    if e == "*" or e == ext then
      return true
    end
  end
  return false
end

local function list_workspace(root)
  root = util.normalize(root)
  local cfg = config.get()
  local notes, assets = {}, {}

  local function walk(dir)
    local ok, iterator = pcall(vim.fs.dir, dir)
    if not ok then
      return
    end
    for name, kind in iterator do
      local full = util.join(dir, name)
      local rel = util.relpath(full, root)
      if not excluded_rel(rel, cfg) then
        if kind == "directory" then
          walk(full)
        elseif kind == "file" then
          if util.has_ext(name, cfg.notes_extensions) then
            notes[#notes + 1] = util.normalize(full)
          elseif is_asset_name(name, cfg) then
            assets[#assets + 1] = util.normalize(full)
          end
        end
      end
    end
  end

  walk(root)
  table.sort(notes)
  table.sort(assets)
  return notes, assets
end

local function add_lookup(lookup, path, root)
  local norm = util.normalize(path)
  local key = norm:lower()
  lookup.by_path[key] = norm
  lookup.by_rel[util.relpath(norm, root):lower()] = norm
  local base = vim.fn.fnamemodify(norm, ":t"):lower()
  local list = lookup.by_name[base]
  if not list then
    list = {}
    lookup.by_name[base] = list
  end
  list[#list + 1] = norm
end

local function new_lookup()
  return { by_path = {}, by_rel = {}, by_name = {} }
end

local function rebuild_lookup(cache)
  local lookup = new_lookup()
  for _, path in pairs(cache.asset_set) do
    add_lookup(lookup, path, cache.root)
  end
  for _, record in pairs(pending) do
    if record.root_key == cache.root_key then
      add_lookup(lookup, record.original, cache.root)
    end
  end
  cache.lookup = lookup
  return lookup
end

-- Lazily list the workspace once (directories only, no note reads). Asset and
-- note reference caches are then maintained incrementally by save/restore.
local function get_cache(root)
  root = util.normalize(root)
  local root_key = root:lower()
  local cache = caches[root_key]
  if not cache then
    local notes, assets = list_workspace(root)
    cache = {
      root = root,
      root_key = root_key,
      asset_set = {},
      note_paths = {},
      notes = {},
      notes_loaded = false,
      lookup = nil,
    }
    for _, path in ipairs(assets) do
      cache.asset_set[path:lower()] = path
    end
    for _, path in ipairs(notes) do
      local normalized = util.normalize(path)
      cache.note_paths[normalized:lower()] = normalized
    end
    caches[root_key] = cache
  end
  if not cache.lookup then
    rebuild_lookup(cache)
  end
  return cache
end

function M.invalidate(root)
  if root then
    caches[util.normalize(root):lower()] = nil
  else
    caches = {}
  end
end

local function lookup_existing(lookup, path)
  return lookup.by_path[util.normalize(path):lower()]
end

local function resolve_ref(raw, note_path, root, lookup)
  raw = util.trim(raw)
  if raw == "" or raw:sub(1, 1) == "#" then
    return nil
  end
  if raw:sub(1, 2) == "//" or raw:match("^%a[%w+.-]*:") then
    return nil
  end
  raw = raw:gsub("[?#].*$", "")
  if raw == "" then
    return nil
  end
  local decoded = util.trim(util.uri_decode(raw)):gsub("\\", "/")
  if decoded == "" or decoded:sub(1, 1) == "#" then
    return nil
  end

  local candidates = {}
  local note_dir = vim.fn.fnamemodify(note_path, ":h")
  if decoded:sub(1, 1) == "/" or decoded:match("^%a:/") then
    candidates[#candidates + 1] = util.normalize(decoded)
    if decoded:sub(1, 1) == "/" then
      candidates[#candidates + 1] = util.join(root, decoded:gsub("^/+", ""))
      candidates[#candidates + 1] = util.join(note_dir, decoded)
    end
  else
    candidates[#candidates + 1] = util.join(note_dir, decoded)
    candidates[#candidates + 1] = util.join(root, decoded)
  end

  for _, candidate in ipairs(candidates) do
    local found = lookup_existing(lookup, candidate)
    if found then
      return found
    end
  end

  -- Assets created after the workspace listing can still be resolved with a
  -- targeted stat (only for asset-like extensions).
  local cfg = config.get()
  for _, candidate in ipairs(candidates) do
    local normalized = util.normalize(candidate)
    if is_asset_name(vim.fn.fnamemodify(normalized, ":t"), cfg)
      and util.file_exists(normalized) then
      return normalized
    end
  end

  local rel_key = decoded:lower():gsub("^/+", "")
  if lookup.by_rel[rel_key] then
    return lookup.by_rel[rel_key]
  end

  local base = rel_key:match("([^/]+)$")
  local list = base and lookup.by_name[base]
  if list then
    if #list == 1 then
      return list[1]
    end
    local note_dir_key = util.normalize(note_dir):lower()
    for _, path in ipairs(list) do
      if util.normalize(vim.fn.fnamemodify(path, ":h")):lower() == note_dir_key then
        return path
      end
    end
    if decoded:find("/", 1, true) then
      for _, path in ipairs(list) do
        local rel = util.relpath(path, root):lower()
        if #rel >= #rel_key and rel:sub(-#rel_key - 1) == "/" .. rel_key then
          return path
        end
      end
    else
      return list[1]
    end
  end
  return nil
end

local function parse_inline_destination(line, start_pos)
  local p = start_pos
  while p <= #line and line:sub(p, p):match("%s") do
    p = p + 1
  end
  if p > #line then
    return nil, p
  end
  if line:sub(p, p) == "<" then
    local close = line:find(">", p + 1, true)
    if not close then
      return nil, p
    end
    local right = line:find(")", close + 1, true)
    return line:sub(p + 1, close - 1), right or close
  end

  local start = p
  local depth = 0
  while p <= #line do
    local ch = line:sub(p, p)
    if ch == "\\" then
      p = p + 2
    elseif ch == "(" then
      depth = depth + 1
      p = p + 1
    elseif ch == ")" then
      if depth == 0 then
        break
      end
      depth = depth - 1
      p = p + 1
    else
      p = p + 1
    end
  end
  if p > #line then
    return nil, p
  end

  local raw = util.trim(line:sub(start, p - 1))
  local dest_end = #raw
  local i = 1
  while i <= #raw do
    local ch = raw:sub(i, i)
    if ch == "\\" then
      i = i + 2
    elseif ch:match("%s") then
      dest_end = i - 1
      break
    else
      i = i + 1
    end
  end
  return raw:sub(1, dest_end), p
end

local function parse_definition_destination(rest)
  rest = util.trim(rest)
  if rest == "" then
    return nil
  end
  if rest:sub(1, 1) == "<" then
    local close = rest:find(">", 2, true)
    if close then
      return rest:sub(2, close - 1)
    end
    return nil
  end
  local i = 1
  while i <= #rest do
    local ch = rest:sub(i, i)
    if ch == "\\" then
      i = i + 2
    elseif ch:match("%s") then
      break
    else
      i = i + 1
    end
  end
  return rest:sub(1, i - 1)
end

-- Extract the set of workspace resource paths referenced by Markdown content.
-- Keys are lowercased absolute paths; values preserve the normalized path.
local function collect_references(content, note_path, root, lookup, given_lines)
  local refs = {}
  local lines = given_lines
    or util.split_lines(tostring(content or ""):gsub("\r\n", "\n"), "\n")

  local function add(raw)
    if not raw or raw == "" then
      return
    end
    raw = raw:gsub("\\ ", " "):gsub("\\([%(%)])", "%1")
    local found = resolve_ref(raw, note_path, root, lookup)
    if found then
      refs[found:lower()] = found
    end
  end

  -- Frontmatter values such as `image: assets/cover.png`.
  if lines[1] == "---" then
    for i = 2, #lines do
      if lines[i]:match("^%-%-%-%s*$") then
        break
      end
      local value = lines[i]:match("^%s*[%w_%-]+%s*:%s*(.-)%s*$")
      if value and value ~= "" then
        value = value:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
        if value:find("[%./]") or value:match("%.[%w]+$") then
          add(value)
        end
      end
    end
  end

  local fence_char, fence_len = nil, 0
  for _, line in ipairs(lines) do
    local marker = line:match("^%s*(`+)") or line:match("^%s*(~+)")
    if fence_char then
      local close = line:match("^%s*(" .. util.escape(fence_char) .. "+)%s*$")
      if close and #close >= fence_len then
        fence_char, fence_len = nil, 0
      end
    elseif marker and #marker >= 3 then
      fence_char, fence_len = marker:sub(1, 1), #marker
    else
      local clean = line:gsub("`[^`]*`", " ")

      -- Inline Markdown links and images.
      local pos = 1
      while true do
        local close_bracket = clean:find("](", pos, true)
        if not close_bracket then
          break
        end
        local dest, finish = parse_inline_destination(clean, close_bracket + 2)
        if dest and dest ~= "" then
          add(dest)
        end
        pos = math.max(close_bracket + 2, (finish or close_bracket) + 1)
        if pos > #clean then
          break
        end
      end

      -- Reference-style link definitions: `[label]: target "title"`.
      local rest = clean:match("^%s*%[[^%]]+%]:%s*(.-)%s*$")
      if rest then
        add(parse_definition_destination(rest))
      end

      -- Wiki links/embeds: `[[file.png]]`, `![[clip.mp4|300]]`.
      local wiki_pos = 1
      while true do
        local open_start, open_end = clean:find("[[", wiki_pos, true)
        if not open_start then
          break
        end
        local close_start = clean:find("]]", open_end + 1, true)
        if not close_start then
          break
        end
        local raw = clean:sub(open_end + 1, close_start - 1)
        local base = raw:match("^([^|#^]+)") or raw
        add(util.trim(base))
        wiki_pos = close_start + 2
      end

      -- HTML media/link attributes.
      for _, quote in ipairs({ '"', "'" }) do
        local pattern = "([%a_][%w_:%-%.]*)%s*=%s*" .. quote
          .. "([^" .. quote .. "]*)" .. quote
        for attr, value in clean:gmatch(pattern) do
          local lower = attr:lower()
          if lower == "src" or lower == "href" or lower == "poster"
            or lower == "data-src" then
            add(value)
          elseif lower == "srcset" then
            for candidate in value:gmatch("[^,]+") do
              local url = util.trim(candidate):match("^(%S+)")
              add(url)
            end
          end
        end
      end

      -- Unquoted HTML attributes.
      for _, attr in ipairs({ "src", "href", "poster" }) do
        for value in clean:gmatch("[%s<]" .. attr .. "%s*=%s*([^%s>\"']+)") do
          add(value)
        end
      end

      -- Include directive.
      local include = clean:match("<!%-%-%s*include:%s*(.-)%s*%-%->")
      if include then
        add(include)
      end

      -- Autolinks / angle-bracket paths.
      for token in clean:gmatch("<([^%s<>]+)>") do
        add(token)
      end
    end
  end
  return refs
end

-- Fill note reference sets for notes that have not been seen yet. Uses the
-- already-loaded index entries when possible to avoid re-reading note files.
local function ensure_notes_loaded(cache)
  if cache.notes_loaded then
    return
  end
  local lookup = cache.lookup or rebuild_lookup(cache)
  local idx = index.cached()
  local same_root = idx
    and util.normalize(idx.root):lower() == cache.root_key
  for note_key, note_path in pairs(cache.note_paths) do
    if not cache.notes[note_key] then
      local refs
      local entry = same_root and idx.by_path[note_key] or nil
      if entry then
        refs = collect_references(nil, note_path, cache.root, lookup, entry.lines)
      else
        local content = util.read_file(note_path)
        if content then
          refs = collect_references(content, note_path, cache.root, lookup)
        end
      end
      cache.notes[note_key] = { path = note_path, refs = refs or {} }
    end
  end
  cache.notes_loaded = true
end

local function used_from_cache(cache)
  local used = {}
  for _, note in pairs(cache.notes) do
    for key, value in pairs(note.refs) do
      used[key] = value
    end
  end
  return used
end

local function ensure_parent_dir(dst)
  local parent = vim.fn.fnamemodify(dst, ":h")
  if parent == "" or parent == dst then
    return
  end
  local parent_key = parent:lower()
  if ensured_dirs[parent_key] then
    return
  end
  if not util.is_dir(parent) then
    vim.fn.mkdir(parent, "p")
  end
  ensured_dirs[parent_key] = true
end

local function move_file(src, dst)
  ensure_parent_dir(dst)
  local ok = uv.fs_rename(src, dst)
  if ok then
    return true
  end
  if uv.fs_copyfile then
    local copied, err = uv.fs_copyfile(src, dst)
    if copied then
      uv.fs_unlink(src)
      return true
    end
    return false, err
  end
  return false
end

local function unique_target(dir, name)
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

local function add_asset_to_cache(root_key, path)
  local cache = caches[root_key]
  if cache then
    local normalized = util.normalize(path)
    cache.asset_set[normalized:lower()] = normalized
    rebuild_lookup(cache)
  end
end

local function restore_pending_key(key)
  local record = pending[key]
  if not record then
    return false
  end
  if util.file_exists(record.original) then
    pending[key] = nil
    pending_count = math.max(0, pending_count - 1)
    add_asset_to_cache(record.root_key, record.original)
    return false
  end
  local ok = move_file(record.moved, record.original)
  if not ok then
    if not util.file_exists(record.moved) then
      pending[key] = nil
      pending_count = math.max(0, pending_count - 1)
    end
    return false
  end
  pending[key] = nil
  pending_count = math.max(0, pending_count - 1)
  add_asset_to_cache(record.root_key, record.original)
  return true
end

--- Capture the resource references from the on-disk version before a save.
--- Uses the cached note refs/index lines when available, reading the note
--- from disk only if neither cache has been populated yet.
function M.capture_before_save(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  M.attach(bufnr)
  local cfg = config.get()
  if not cfg.track_assets_on_save then
    before_save[bufnr] = nil
    return
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" or not util.has_ext(path, cfg.notes_extensions) then
    before_save[bufnr] = nil
    return
  end
  local root = index.find_root()
  local cache = get_cache(root)
  local normalized_path = util.normalize(path)
  local path_key = normalized_path:lower()
  local old_refs
  local note = cache.notes[path_key]
  if note then
    old_refs = note.refs
  else
    local idx = index.cached()
    local entry = idx
      and util.normalize(idx.root):lower() == cache.root_key
      and idx.by_path[path_key]
      or nil
    if entry then
      old_refs = collect_references(nil, normalized_path, cache.root, cache.lookup, entry.lines)
      cache.notes[path_key] = { path = normalized_path, refs = old_refs }
    else
      local content = util.read_file(normalized_path)
      if content then
        old_refs = collect_references(content, normalized_path, cache.root, cache.lookup)
        cache.notes[path_key] = { path = normalized_path, refs = old_refs }
      else
        old_refs = {}
      end
    end
  end
  before_save[bufnr] = {
    path = normalized_path,
    root = cache.root,
    root_key = cache.root_key,
    refs = old_refs,
  }
end

-- Restore pending resources that are referenced again in the buffer (for
-- example after undoing a deletion that had already been saved).
function M.restore_referenced_in_buffer(bufnr)
  if pending_count == 0 then
    return 0
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cfg = config.get()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" or not util.has_ext(path, cfg.notes_extensions) then
    return 0
  end
  local root = util.normalize(index.find_root())
  local root_key = root:lower()
  local lookup = new_lookup()
  local added = false
  for _, record in pairs(pending) do
    if record.root_key == root_key then
      add_lookup(lookup, record.original, root)
      added = true
    end
  end
  if not added then
    return 0
  end
  local normalized_path = util.normalize(path)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local refs = collect_references(nil, normalized_path, root, lookup, lines)
  local restored = 0
  for key in pairs(refs) do
    if pending[key] and restore_pending_key(key) then
      restored = restored + 1
    end
  end
  if restored > 0 then
    -- Remember the restored references even before this buffer is saved so
    -- removing one again in the same edit session can be tracked. Resolve
    -- against the full workspace lookup so other asset refs are preserved.
    local cache = caches[root_key] or get_cache(root)
    local path_key = normalized_path:lower()
    cache.note_paths[path_key] = normalized_path
    cache.notes[path_key] = {
      path = normalized_path,
      refs = collect_references(nil, normalized_path, cache.root, cache.lookup, lines),
    }
  end
  return restored
end

function M.on_text_changed(bufnr)
  if pending_count == 0 then
    return 0
  end
  return M.restore_referenced_in_buffer(bufnr)
end

--- Watch a Markdown buffer so undo/redo can restore tracked resources even
--- when Neovim defers TextChanged until the next main-loop iteration.
function M.attach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if attached[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  attached[bufnr] = true
  local ok = vim.api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, buf)
      if pending_count > 0 then
        M.restore_referenced_in_buffer(buf)
      end
    end,
    on_detach = function(_, buf)
      attached[buf] = nil
    end,
  })
  if not ok then
    attached[bufnr] = nil
  end
end

--- Inspect the just-saved note for resources that are no longer referenced by
--- any note in the workspace, moving them to the unused-assets directory.
--- All workspace state comes from the in-memory cache; no extra file reads.
function M.on_save(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  M.attach(bufnr)
  local cfg = config.get()
  local path = vim.api.nvim_buf_get_name(bufnr)
  local root = util.normalize(index.find_root())

  if pending_count > 0 then
    M.restore_referenced_in_buffer(bufnr)
  end

  local old = before_save[bufnr]
  before_save[bufnr] = nil
  if not cfg.track_assets_on_save or not old then
    return 0
  end
  if path == "" or not util.has_ext(path, cfg.notes_extensions) then
    return 0
  end
  local normalized_path = util.normalize(path)
  local root_key = root:lower()
  if old.path ~= normalized_path or old.root_key ~= root_key then
    return 0
  end

  local cache = get_cache(root)
  local path_key = normalized_path:lower()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local new_refs = collect_references(nil, normalized_path, cache.root, cache.lookup, lines)
  cache.note_paths[path_key] = normalized_path
  cache.notes[path_key] = { path = normalized_path, refs = new_refs }

  local candidates = {}
  for key, actual in pairs(old.refs or {}) do
    if not new_refs[key] and not pending[key] then
      candidates[#candidates + 1] = actual
    end
  end
  if #candidates == 0 then
    return 0
  end

  ensure_notes_loaded(cache)
  local used = used_from_cache(cache)
  local target_dir = util.join(cache.root, unused_dir_rel(cfg))
  local moved = 0
  for _, actual in ipairs(candidates) do
    local key = actual:lower()
    if not used[key] and not pending[key] then
      local target = unique_target(target_dir, vim.fn.fnamemodify(actual, ":t"))
      if move_file(actual, target) then
        pending[key] = {
          original = actual,
          moved = target,
          root = cache.root,
          root_key = cache.root_key,
          status = "deleted",
        }
        pending_count = pending_count + 1
        cache.asset_set[key] = nil
        moved = moved + 1
      end
    end
  end
  if moved > 0 then
    rebuild_lookup(cache)
  end
  return moved
end

--- Move every unused resource in the workspace to `unused_assets_dir`.
--- Returns a list of `{ from = ..., to = ... }` records.
function M.clean_unused()
  local cfg = config.get()
  local root = util.normalize(index.find_root())
  local root_key = root:lower()
  local notes, assets = list_workspace(root)
  local cache = {
    root = root,
    root_key = root_key,
    asset_set = {},
    note_paths = {},
    notes = {},
    notes_loaded = true,
    lookup = nil,
  }
  for _, path in ipairs(assets) do
    cache.asset_set[path:lower()] = path
  end
  for _, path in ipairs(notes) do
    local normalized = util.normalize(path)
    cache.note_paths[normalized:lower()] = normalized
  end
  caches[root_key] = cache
  rebuild_lookup(cache)
  for note_key, note_path in pairs(cache.note_paths) do
    local content = util.read_file(note_path)
    cache.notes[note_key] = {
      path = note_path,
      refs = content and collect_references(content, note_path, root, cache.lookup) or {},
    }
  end

  local used = used_from_cache(cache)
  local target_dir = util.join(root, unused_dir_rel(cfg))
  local moved = {}
  for _, asset in ipairs(assets) do
    local normalized = util.normalize(asset)
    local key = normalized:lower()
    if not used[key] and not pending[key] then
      local target = unique_target(target_dir, vim.fn.fnamemodify(normalized, ":t"))
      if move_file(normalized, target) then
        moved[#moved + 1] = { from = normalized, to = target }
        cache.asset_set[key] = nil
      end
    end
  end
  if #moved > 0 then
    rebuild_lookup(cache)
  end
  return moved
end

--- Finalize pending deletions for workspaces that no longer have any loaded
--- Markdown buffer (for example after closing the last note of a workspace).
function M.on_buffer_closed(bufnr)
  if bufnr then
    before_save[bufnr] = nil
    attached[bufnr] = nil
  end
  if pending_count == 0 then
    return 0
  end
  local roots = {}
  for _, record in pairs(pending) do
    local root = util.normalize(record.root)
    roots[root:lower()] = root
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if buf ~= bufnr and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf) then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= "" then
        local norm = util.normalize(name):lower()
        for key, root in pairs(roots) do
          local prefix = root:lower() .. "/"
          if norm:sub(1, #prefix) == prefix then
            roots[key] = nil
          end
        end
      end
    end
  end
  local removed = 0
  for _, root in pairs(roots) do
    removed = removed + M.cleanup_pending(root)
  end
  return removed
end

--- Finalize pending deletions. Called when leaving Neovim or the workspace.
function M.cleanup_pending(root)
  local root_key = root and util.normalize(root):lower() or nil
  local removed = 0
  for key, record in pairs(pending) do
    if not root_key or record.root_key == root_key then
      uv.fs_unlink(record.moved)
      pending[key] = nil
      removed = removed + 1
    end
  end
  if removed > 0 then
    pending_count = 0
    for _ in pairs(pending) do
      pending_count = pending_count + 1
    end
    for _, cache in pairs(caches) do
      rebuild_lookup(cache)
    end
    for buf, saved in pairs(before_save) do
      if not root_key or saved.root_key == root_key then
        before_save[buf] = nil
      end
    end
  end
  return removed
end

-- Read-only helpers useful for integrations/tests.
function M.pending()
  return vim.deepcopy(pending)
end

function M.references_for_content(content, note_path, root)
  root = util.normalize(root or index.find_root())
  local cache = get_cache(root)
  return collect_references(
    content,
    note_path and util.normalize(note_path) or util.join(root, "note.md"),
    cache.root,
    cache.lookup
  )
end

return M
