-- Resolve HTTP(S) page titles asynchronously and update Markdown links.
--
-- The module understands inline links (`[label](url)`), reference definitions
-- (`[label]: url "title"`), autolinks (`<url>`) and bare URLs. Network requests
-- run through `vim.system` and never block the editor.

local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local ns = vim.api.nvim_create_namespace("foam-aio-url")
local title_cache = {}
local title_cache_count = 0
local pending = {}

local escape_markdown_label = util.escape_markdown_label
local escape_md_quote = util.escape_md_quote

-- Shared table reused for error-notifying updates to avoid per-call allocations.
local error_opts = { notify_errors = true }

-- Fence-close patterns indexed by the fence character; built once to avoid
-- allocating a pattern string per scanned line.
local fence_close_patterns = {
  ["`"] = "^%s*`+%s*$",
  ["~"] = "^%s*~+%s*$",
}

local function is_space_byte(b)
  return b == 32 or b == 9 or b == 10 or b == 13
end

local named_entities = {
  amp = "&",
  lt = "<",
  gt = ">",
  quot = '"',
  apos = "'",
  nbsp = " ",
  ndash = "–",
  mdash = "—",
  hellip = "…",
  copy = "©",
  reg = "®",
  trade = "™",
  laquo = "«",
  raquo = "»",
  lsquo = "‘",
  rsquo = "’",
  ldquo = "“",
  rdquo = "”",
  middot = "·",
  bull = "•",
}

local function find_executable(names)
  for _, name in ipairs(names) do
    if vim.fn.executable(name) == 1 then
      return name
    end
  end
  return nil
end

local function codepoint_char(n)
  if not n or n <= 0 or n > 0x10FFFF then
    return nil
  end
  local ok, value = pcall(vim.fn.nr2char, n)
  if ok and type(value) == "string" and value ~= "" then
    return value
  end
  return nil
end

function M.decode_html_entities(text)
  local s = tostring(text or "")
  s = s:gsub("&#[xX](%x+);?", function(hex)
    return codepoint_char(tonumber(hex, 16)) or ("&#x" .. hex .. ";")
  end)
  s = s:gsub("&#(%d+);?", function(dec)
    return codepoint_char(tonumber(dec, 10)) or ("&#" .. dec .. ";")
  end)
  s = s:gsub("&([%a][%w]+);", function(name)
    return named_entities[name:lower()] or ("&" .. name .. ";")
  end)
  return s
end

function M.is_http_url(value)
  if type(value) ~= "string" then
    return false
  end
  local s = util.trim(value)
  return s:lower():match("^https?://[^%s]+$") ~= nil
end

local function clean_title(raw)
  local s = tostring(raw or "")
  s = s:gsub("<[^>]*>", " ")
  s = M.decode_html_entities(s)
  s = s:gsub("[\r\n\t]+", " ")
  s = s:gsub("%s+", " ")
  s = util.trim(s)
  if s == "" then
    return nil
  end
  local ok, truncated = pcall(vim.fn.strcharpart, s, 0, 240)
  if ok and type(truncated) == "string" and truncated ~= "" then
    s = truncated
  end
  return s
end

local function parse_attrs(tag)
  local attrs = {}
  for k, v in tag:gmatch('([%w_:%-]+)%s*=%s*"([^"]*)"') do
    attrs[k:lower()] = v
  end
  for k, v in tag:gmatch("([%w_:%-]+)%s*=%s*'([^']*)'") do
    attrs[k:lower()] = v
  end
  return attrs
end

--- Extract a readable title from HTML content.
function M.extract_title(html)
  if type(html) ~= "string" or html == "" then
    return nil
  end
  html = html:gsub("<!%-%-.-%-%->", " ")
  local lower = html:lower()

  local start = lower:find("<title[%s>]")
  if start then
    local open_end = lower:find(">", start, true)
    if open_end then
      local close = lower:find("</title%s*>", open_end + 1)
      if close then
        local title = clean_title(html:sub(open_end + 1, close - 1))
        if title then
          return title
        end
      end
    end
  end

  local og_title
  local twitter_title
  local pos = 1
  while true do
    local meta_start = lower:find("<meta[%s>]", pos)
    if not meta_start then
      break
    end
    local tag_end = lower:find(">", meta_start, true)
    if not tag_end then
      break
    end
    local attrs = parse_attrs(html:sub(meta_start, tag_end))
    local key = (attrs.property or attrs.name or ""):lower()
    if attrs.content and attrs.content ~= "" then
      if not og_title and key == "og:title" then
        og_title = clean_title(attrs.content)
      elseif not twitter_title and key == "twitter:title" then
        twitter_title = clean_title(attrs.content)
      end
    end
    pos = tag_end + 1
  end
  if og_title then
    return og_title
  end
  if twitter_title then
    return twitter_title
  end

  local h1_start = lower:find("<h1[%s>]")
  if h1_start then
    local open_end = lower:find(">", h1_start, true)
    if open_end then
      local close = lower:find("</h1%s*>", open_end + 1)
      if close then
        local heading = clean_title(html:sub(open_end + 1, close - 1))
        if heading then
          return heading
        end
      end
    end
  end
  return nil
end

local function convert_charset(raw)
  if type(raw) ~= "string" then
    return raw
  end
  local head = raw:sub(1, 4096):lower()
  local charset = head:match('charset%s*=%s*["\']?([%w_%-]+)')
  if not charset or charset == "utf-8" or charset == "utf8" or charset == "us-ascii" then
    return raw
  end
  charset = charset:gsub("gb2312", "gbk")
  local ok, converted = pcall(vim.fn.iconv, raw, charset, "utf-8")
  if ok and type(converted) == "string" and converted ~= "" then
    return converted
  end
  return raw
end

local function fetch_command(url)
  local cfg = config.get()
  local timeout = tonumber(cfg.url_title_timeout) or 15
  local ua = cfg.url_title_user_agent or "Mozilla/5.0 (compatible; foam-aio.nvim)"
  local curl = find_executable({ "curl", "curl.exe" })
  if curl then
    return {
      curl,
      "-fsSL",
      "--compressed",
      "--max-time",
      tostring(timeout),
      "--connect-timeout",
      "5",
      "--max-redirs",
      "5",
      "--max-filesize",
      "2097152",
      "-A",
      ua,
      url,
    }, { text = false, timeout = (timeout + 5) * 1000 }
  end
  local wget = find_executable({ "wget", "wget.exe" })
  if wget then
    return {
      wget,
      "-qO-",
      "--timeout=" .. tostring(timeout),
      "--tries=1",
      "--max-redirect=5",
      "-U",
      ua,
      url,
    }, { text = false, timeout = (timeout + 5) * 1000 }
  end
  if vim.fn.has("win32") == 1 then
    local ps = find_executable({ "powershell", "pwsh" })
    if ps then
      local quoted = url:gsub("'", "''")
      return {
        ps,
        "-NoProfile",
        "-Command",
        "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; $ProgressPreference='SilentlyContinue'; "
          .. "(Invoke-WebRequest -UseBasicParsing -Uri '" .. quoted .. "').Content",
      }, { text = false, timeout = (timeout + 5) * 1000 }
    end
  end
  return nil
end

--- Fetch the title of an HTTP(S) URL asynchronously.
--- Calls `callback(ok, title, error_message)` on the main loop. Results are
--- cached in memory and concurrent requests for the same URL are coalesced.
function M.fetch_title(url, callback)
  local target = util.trim(url or "")
  if not M.is_http_url(target) then
    if callback then
      vim.schedule(function()
        callback(false, nil, "not an http(s) URL")
      end)
    end
    return false
  end

  local cached = title_cache[target]
  if cached then
    if callback then
      vim.schedule(function()
        callback(true, cached, nil)
      end)
    end
    return true
  end

  if pending[target] then
    if callback then
      table.insert(pending[target], callback)
    end
    return true
  end

  local cmd, opts = fetch_command(target)
  if not cmd then
    if callback then
      vim.schedule(function()
        callback(false, nil, "no downloader found (install curl or wget)")
      end)
    end
    return false
  end

  pending[target] = callback and { callback } or {}
  local started, err = pcall(vim.system, cmd, opts, function(result)
    vim.schedule(function()
      local waiters = pending[target] or {}
      pending[target] = nil
      local ok, title, reason = false, nil, nil
      if result.code ~= 0 then
        local stderr = util.trim(result.stderr or "")
        reason = stderr ~= "" and stderr or ("request failed (exit " .. tostring(result.code) .. ")")
      else
        local body = convert_charset(result.stdout or "")
        title = M.extract_title(body)
        if title then
          ok = true
        else
          reason = "no title found"
        end
      end
      if ok then
        if not title_cache[target] then
          title_cache_count = title_cache_count + 1
        end
        title_cache[target] = title
        -- Bound memory for long-running sessions; the cache is best-effort.
        if title_cache_count > 512 then
          title_cache = {}
          title_cache_count = 0
        end
      end
      for _, cb in ipairs(waiters) do
        pcall(cb, ok, title, reason)
      end
    end)
  end)
  if not started then
    pending[target] = nil
    if callback then
      vim.schedule(function()
        callback(false, nil, tostring(err))
      end)
    end
    return false
  end
  return true
end

local function in_ranges(ranges, pos)
  for _, range in ipairs(ranges) do
    if pos >= range[1] and pos <= range[2] then
      return true
    end
  end
  return false
end

local function mark_code_spans(line, occupied)
  local pos = 1
  while pos <= #line do
    local tick_start, tick_end = line:find("`+", pos)
    if not tick_start then
      break
    end
    local ticks = line:sub(tick_start, tick_end)
    local close = line:find(ticks, tick_end + 1, true)
    if close then
      occupied[#occupied + 1] = { tick_start, close + #ticks - 1 }
      pos = close + #ticks
    else
      pos = tick_end + 1
    end
  end
end

local function parse_destination(line, p)
  local n = #line
  while p <= n and is_space_byte(line:byte(p)) do
    p = p + 1
  end
  if p > n then
    return nil
  end
  local dest
  if line:byte(p) == 60 then -- "<"
    local close = line:find(">", p + 1, true)
    if not close then
      return nil
    end
    dest = line:sub(p + 1, close - 1)
    p = close + 1
  else
    local depth = 0
    local q = p
    while q <= n do
      local b = line:byte(q)
      if b == 92 then -- backslash
        q = q + 2
      elseif b == 40 then -- "("
        depth = depth + 1
        q = q + 1
      elseif b == 41 then -- ")"
        if depth == 0 then
          break
        end
        depth = depth - 1
        q = q + 1
      elseif is_space_byte(b) then
        break
      else
        q = q + 1
      end
    end
    dest = line:sub(p, q - 1)
    p = q
  end

  if dest == "" then
    return nil
  end

  local close_paren
  local q = p
  local quote
  while q <= n do
    local b = line:byte(q)
    if b == 92 then
      q = q + 2
    elseif quote then
      if b == quote then
        quote = nil
      end
      q = q + 1
    elseif b == 34 or b == 39 then -- " or '
      quote = b
      q = q + 1
    elseif b == 41 then -- ")"
      close_paren = q
      break
    else
      q = q + 1
    end
  end
  if not close_paren then
    return nil
  end
  return dest, close_paren
end

local function collect_inline_links(line, targets, occupied)
  local pos = 1
  while true do
    local close_bracket = line:find("](", pos, true)
    if not close_bracket then
      break
    end
    local open
    local q = close_bracket - 1
    while q >= 1 do
      local b = line:byte(q)
      if b == 91 then -- "["
        local escapes = 0
        local k = q - 1
        while k >= 1 and line:byte(k) == 92 do -- backslash
          escapes = escapes + 1
          k = k - 1
        end
        if escapes % 2 == 0 then
          open = q
        end
        break
      end
      q = q - 1
    end
    if open and not in_ranges(occupied, open) and not in_ranges(occupied, close_bracket) then
      local dest, close_paren = parse_destination(line, close_bracket + 2)
      if dest then
        local is_image = open > 1 and line:byte(open - 1) == 33 -- "!"
        occupied[#occupied + 1] = { is_image and (open - 1) or open, close_paren }
        local url = util.trim(dest)
        if not is_image and M.is_http_url(url) then
          local trimmed = util.trim(line:sub(open + 1, close_bracket - 1))
          local placeholder = trimmed == "" or trimmed == url or trimmed:match("^https?://") ~= nil
          targets[#targets + 1] = {
            kind = "label",
            url = url,
            placeholder = placeholder,
            start_col = open,
            end_col = close_bracket - 1,
          }
        end
        pos = close_paren + 1
      else
        pos = close_bracket + 2
      end
    else
      pos = close_bracket + 2
    end
  end
end

local function collect_autolinks(line, lower, targets, occupied)
  local pos = 1
  while true do
    local start = lower:find("<http", pos, true)
    if not start then
      break
    end
    local close = line:find(">", start + 1, true)
    if not close then
      break
    end
    if not in_ranges(occupied, start) then
      local inner = util.trim(line:sub(start + 1, close - 1))
      if M.is_http_url(inner) then
        occupied[#occupied + 1] = { start, close }
        targets[#targets + 1] = {
          kind = "replace",
          url = inner,
          placeholder = true,
          start_col = start - 1,
          end_col = close,
        }
      end
    end
    pos = close + 1
  end
end

local function trim_url_end(url)
  local n = #url
  local opens, closes = 0, 0
  for i = 1, n do
    local b = url:byte(i)
    if b == 40 then
      opens = opens + 1
    elseif b == 41 then
      closes = closes + 1
    end
  end
  while n > 0 do
    local b = url:byte(n)
    if b == 46 or b == 44 or b == 59 or b == 58 or b == 33
      or b == 63 or b == 93 or b == 125 then
      n = n - 1
    elseif b == 41 and closes > opens then
      closes = closes - 1
      n = n - 1
    else
      break
    end
  end
  return url:sub(1, n)
end

local function collect_bare_urls(line, lower, targets, occupied)
  local pos = 1
  while pos <= #line do
    local http = lower:find("http://", pos, true)
    local https = lower:find("https://", pos, true)
    local start
    if http and https then
      start = math.min(http, https)
    else
      start = http or https
    end
    if not start then
      break
    end
    local skip = false
    if in_ranges(occupied, start) then
      skip = true
    elseif start > 1 then
      local prev = line:byte(start - 1)
      if prev == 61 or prev == 34 or prev == 39 or prev == 96 or prev == 60 then
        skip = true
      end
    end
    if skip then
      pos = start + 1
    else
      local token = line:sub(start):match("^[^%s<>\"'`|]+") or ""
      local url = trim_url_end(token)
      if url ~= "" and M.is_http_url(url) then
        local finish = start + #url - 1
        if not in_ranges(occupied, start) then
          occupied[#occupied + 1] = { start, finish }
          targets[#targets + 1] = {
            kind = "replace",
            url = url,
            placeholder = true,
            start_col = start - 1,
            end_col = finish,
          }
        end
        pos = start + math.max(1, #url)
      else
        pos = start + 1
      end
    end
  end
end

local function parse_definition(line)
  local prefix = line:match("^(%s*%[[^%]]+%]:%s*)")
  if not prefix then
    return nil
  end
  local p = #prefix + 1
  if p > #line then
    return nil
  end
  local url, url_end
  if line:sub(p, p) == "<" then
    local close = line:find(">", p + 1, true)
    if not close then
      return nil
    end
    url = line:sub(p + 1, close - 1)
    url_end = close
  else
    local token = line:sub(p):match("^(%S+)")
    if not token then
      return nil
    end
    url = token
    url_end = p + #token - 1
  end
  if not M.is_http_url(url) then
    return nil
  end
  local q = url_end + 1
  while q <= #line and line:sub(q, q):match("%s") do
    q = q + 1
  end
  local title
  local title_start, title_end
  if q <= #line then
    local ch = line:sub(q, q)
    local closer = ch == '"' and '"' or (ch == "'" and "'" or (ch == "(" and ")" or nil))
    if closer then
      local close = line:find(closer, q + 1, true)
      if close then
        title = line:sub(q + 1, close - 1)
        title_start = q - 1
        title_end = close
      end
    end
  end
  local placeholder = not title or util.trim(title) == "" or title == url
  return {
    kind = "definition_title",
    url = url,
    placeholder = placeholder,
    insert = title_start == nil,
    start_col = title_start or #line,
    end_col = title_end or #line,
  }
end

local function collect_targets(line, force)
  if line == nil or line:match("^%s*$") then
    return {}
  end
  local definition = parse_definition(line)
  if definition then
    if force or definition.placeholder then
      return { definition }
    end
    return {}
  end

  local occupied = {}
  local targets = {}
  local lower = line:lower()
  mark_code_spans(line, occupied)
  collect_inline_links(line, targets, occupied)
  collect_autolinks(line, lower, targets, occupied)
  collect_bare_urls(line, lower, targets, occupied)

  if force then
    return targets
  end
  local filtered = {}
  for _, target in ipairs(targets) do
    if target.placeholder then
      filtered[#filtered + 1] = target
    end
  end
  return filtered
end

local function apply_edit(bufnr, mark_id, text)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  local pos = vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, mark_id, { details = true })
  if not pos or #pos < 2 then
    return
  end
  local row, col = pos[1], pos[2]
  local details = pos[3] or {}
  local end_row = details.end_row or row
  local end_col = details.end_col or col
  local ok = pcall(vim.api.nvim_buf_set_text, bufnr, row, col, end_row, end_col, { text })
  if ok then
    pcall(vim.api.nvim_buf_del_extmark, bufnr, ns, mark_id)
  end
end

local function schedule_update(bufnr, lnum, target, opts)
  opts = opts or {}
  local row = lnum - 1
  local mark_id
  if target.start_col == target.end_col then
    mark_id = vim.api.nvim_buf_set_extmark(bufnr, ns, row, target.start_col, {})
  else
    mark_id = vim.api.nvim_buf_set_extmark(bufnr, ns, row, target.start_col, {
      end_row = row,
      end_col = target.end_col,
      right_gravity = true,
      end_right_gravity = false,
    })
  end
  if not mark_id then
    return false
  end

  M.fetch_title(target.url, function(ok, title, err)
    if not ok or not title or title == "" then
      if opts.notify_errors then
        util.notify("URL title failed: " .. target.url .. (err and (" (" .. err .. ")") or ""), "WARN")
      end
      return
    end
    local text
    if target.kind == "label" then
      text = escape_markdown_label(title)
    elseif target.kind == "replace" then
      text = "[" .. escape_markdown_label(title) .. "](" .. target.url .. ")"
    elseif target.kind == "definition_title" then
      if target.insert then
        text = ' "' .. escape_md_quote(title) .. '"'
      else
        text = '"' .. escape_md_quote(title) .. '"'
      end
    end
    if text then
      apply_edit(bufnr, mark_id, text)
    end
  end)
  return true
end

--- Update a known Markdown link label range with the title of `url`.
function M.update_label_at(bufnr, row, start_col, end_col, url, opts)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local target = util.trim(url or "")
  if not M.is_http_url(target) then
    return false
  end
  return schedule_update(bufnr, row + 1, {
    kind = "label",
    url = target,
    start_col = start_col,
    end_col = end_col,
  }, opts or {})
end

--- Resolve links/URLs on one 1-based line of a buffer.
function M.resolve_line(bufnr, lnum, opts)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return 0
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)
  local line = lines[1]
  if not line then
    return 0
  end
  local count = 0
  for _, target in ipairs(collect_targets(line, opts.force)) do
    if schedule_update(bufnr, lnum, target, opts) then
      count = count + 1
    end
  end
  return count
end

local function scan_active_lines(bufnr, fn)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local start = 1
  if lines[1] == "---" then
    for i = 2, #lines do
      if lines[i]:match("^%-%-%-%s*$") then
        start = i + 1
        break
      end
    end
  end
  local fence_char, fence_len = nil, 0
  for i = start, #lines do
    local line = lines[i]
    if fence_char then
      local close = line:match(fence_close_patterns[fence_char])
      if close and #close >= fence_len then
        fence_char, fence_len = nil, 0
      end
    else
      local marker = line:match("^%s*(`+)") or line:match("^%s*(~+)")
      if marker and #marker >= 3 then
        fence_char, fence_len = marker:sub(1, 1), #marker
      else
        fn(i, line)
      end
    end
  end
end

--- Command entry point.
--- * `:FoamResolveUrl` resolves URLs on the cursor line (updating existing
---   labels) or placeholder links/bare URLs in the buffer.
--- * `:FoamResolveUrl all` updates every URL link in the buffer.
function M.resolve(arg)
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].modifiable then
    util.notify("Current buffer is not editable", "WARN")
    return 0
  end
  local mode = util.trim(arg or ""):lower()
  local count = 0
  if mode == "all" then
    scan_active_lines(bufnr, function(lnum, line)
      for _, target in ipairs(collect_targets(line, true)) do
        if schedule_update(bufnr, lnum, target, error_opts) then
          count = count + 1
        end
      end
    end)
  else
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
    local line_targets = collect_targets(line, true)
    if #line_targets > 0 then
      for _, target in ipairs(line_targets) do
        if schedule_update(bufnr, lnum, target, error_opts) then
          count = count + 1
        end
      end
    else
      scan_active_lines(bufnr, function(row, text)
        for _, target in ipairs(collect_targets(text, false)) do
          if schedule_update(bufnr, row, target, error_opts) then
            count = count + 1
          end
        end
      end)
    end
  end

  if count == 0 then
    util.notify("No URL or Markdown link found to resolve", "INFO")
  else
    util.notify("Resolving " .. count .. " URL title(s)...", "INFO")
  end
  return count
end

return M
