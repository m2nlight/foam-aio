local uv = vim.uv or vim.loop

local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")
local highlight = require("foam-aio.highlight")
local raw_html = require("foam-aio.html")
local assets = require("foam-aio.assets")

local M = {}

local server = nil
local clients = {}
local version = 0
local current_buf = nil
local refresh_group = nil
local refresh_timer = nil

local audio_ext = { mp3 = true, wav = true, ogg = true, m4a = true, flac = true, aac = true }
local video_ext = { mp4 = true, webm = true, ogv = true, mov = true, m4v = true }
local file_mime = {
  md = "text/markdown", markdown = "text/markdown", txt = "text/plain",
  png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif",
  webp = "image/webp", svg = "image/svg+xml", pdf = "application/pdf",
  mp3 = "audio/mpeg", wav = "audio/wav", ogg = "audio/ogg", m4a = "audio/mp4",
  flac = "audio/flac", mp4 = "video/mp4", webm = "video/webm", ogv = "video/ogg",
  mov = "video/quicktime",
}

local emojis = {
  smile = "😄", smiley = "😃", grin = "😁", joy = "😂", laughing = "😆",
  wink = "😉", blush = "😊", heart_eyes = "😍", sunglasses = "😎",
  thinking = "🤔", confused = "😕", worried = "😟", cry = "😢", sob = "😭",
  angry = "😠", rage = "😡", sleeping = "😴", neutral_face = "😐",
  heart = "❤️", red_heart = "❤️", orange_heart = "🧡", yellow_heart = "💛",
  green_heart = "💚", blue_heart = "💙", purple_heart = "💜", black_heart = "🖤",
  broken_heart = "💔", two_hearts = "💕", sparkling_heart = "💖",
  ["+1"] = "👍", ["-1"] = "👎", thumbsup = "👍", thumbsdown = "👎",
  ok_hand = "👌", clap = "👏", wave = "👋", raised_hands = "🙌",
  pray = "🙏", muscles = "💪", point_right = "👉", point_left = "👈",
  eyes = "👀", brain = "🧠", tada = "🎉", confetti_ball = "🎊",
  rocket = "🚀", fire = "🔥", star = "⭐", star2 = "🌟", sparkles = "✨",
  zap = "⚡", lightning = "⚡", sun = "☀️", moon = "🌙", cloud = "☁️",
  rainbow = "🌈", snowflake = "❄️", ocean = "🌊",
  white_check_mark = "✅", heavy_check_mark = "✔️", check = "✔️",
  x = "❌", negative_squared_cross_mark = "❎", warning = "⚠️",
  info = "ℹ️", question = "❓", exclamation = "❗", bangbang = "‼️",
  bulb = "💡", idea = "💡", memo = "📝", pencil = "✏️", page = "📄",
  book = "📖", books = "📚", notebook = "📓", clipboard = "📋",
  computer = "💻", laptop = "💻", desktop = "🖥️", phone = "📱",
  email = "📧", mail = "✉️", link = "🔗", lock = "🔒", unlock = "🔓",
  key = "🔑", house = "🏠", home = "🏡", car = "🚗", plane = "✈️",
  train = "🚆", bike = "🚲", ship = "🚢",
  coffee = "☕", tea = "🍵", beer = "🍺", wine = "🍷", cake = "🎂",
  pizza = "🍕", apple = "🍎", banana = "🍌", food = "🍽️",
  bug = "🐛", worm = "🪱", wrench = "🔧", gear = "⚙️", hammer = "🔨",
  tools = "🛠️", chart = "📊", bar_chart = "📊", graph = "📈",
  moneybag = "💰", dollar = "💵", gift = "🎁", bell = "🔔",
  ["100"] = "💯", white_circle = "⚪", black_circle = "⚫", red_circle = "🔴",
  blue_circle = "🔵", green_circle = "🟢", arrow_right = "➡️",
  arrow_left = "⬅️", arrow_up = "⬆️", arrow_down = "⬇️",
  trophy = "🏆", medal = "🏅", robot = "🤖", ghost = "👻",
  cat = "🐱", dog = "🐶", bird = "🐦", fish = "🐟", tree = "🌳",
  flower = "🌸", seed = "🌱", globe = "🌍", clock = "⏰", hourglass = "⌛",
}

local alerts = {
  note = { title = "Note", icon = "ℹ️" },
  tip = { title = "Tip", icon = "💡" },
  important = { title = "Important", icon = "❗" },
  warning = { title = "Warning", icon = "⚠️" },
  caution = { title = "Caution", icon = "🚨" },
}

local function slashes(path)
  return util.normalize(path):gsub("\\", "/")
end

local style_themes = { "auto", "github", "github-dark", "academic", "minimal", "newspaper" }
local style_state = { theme = "auto", css = "" }

-- ===========================================================================
-- Preview styles.
-- ===========================================================================

local function style_path()
  local root = config.get().root or index.build().root
  local file = config.get().preview_style_file or ".foam/preview.css"
  if file:match("^%a[%w+.-]*://") or file:sub(1, 1) == "/" then
    return slashes(file)
  end
  return slashes(util.join(root, file))
end

local function load_style()
  local cfg = config.get()
  local theme = cfg.preview_theme or "auto"
  local css = cfg.preview_custom_css or ""
  if cfg.preview_style_file ~= false then
    local path = style_path()
    if util.file_exists(path) then
      local raw = util.read_file(path) or ""
      local saved_theme = raw:match("^%s*/%*%s*foam%-theme:%s*([%w%-]+)%s*%*/")
      if saved_theme and vim.tbl_contains(style_themes, saved_theme) then
        theme = saved_theme
      end
      css = raw:gsub("^%s*/%*%s*foam%-theme:[^\n]*\n?", "")
    end
  end
  style_state.theme = theme
  style_state.css = css
end

local function ensure_parent(path)
  local parent = path:match("^(.*)/[^/]+$")
  if not parent or parent == "" then
    return
  end
  local current = ""
  for part in parent:gmatch("[^/]+") do
    current = current == "" and part or current .. "/" .. part
    if not uv.fs_stat(current) then
      uv.fs_mkdir(current, 493) -- 0755
    end
  end
end

local function save_style(theme, css)
  style_state.theme = theme
  style_state.css = css
  if config.get().preview_style_file == false then
    return false, "Saving disabled"
  end

  local path = style_path()
  ensure_parent(path)
  local f = io.open(path, "wb")
  if not f then
    return false, "Cannot write " .. path
  end
  f:write("/* foam-theme: " .. theme .. " */\n" .. css)
  f:close()
  return true, nil
end

-- ===========================================================================
-- Markdown rendering (pure Lua, focused on the constructs used in notes).
-- ===========================================================================

local function escape_html(s)
  return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function normalize_rel(path)
  local parts = {}
  for part in slashes(path):gmatch("[^/]+") do
    if part == ".." then
      if #parts > 0 then
        table.remove(parts)
      end
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  return table.concat(parts, "/")
end

local function within_root(path, root)
  local p = slashes(path):gsub("/+$", "")
  local r = slashes(root):gsub("/+$", "")
  return p:lower():sub(1, #r + 1) == r:lower() .. "/"
end

local function unescape_amp(s)
  return s:gsub("&amp;", "&")
end

-- Rewrite note-relative paths to the preview server's file route. External
-- URLs, data URLs and fragments are left alone.
local function file_url(src, base_dir, idx)
  if not src or src == "" then
    return src
  end
  if src:match("^%a[%w+.-]*://") or src:match("^//") or src:match("^data:") or src:sub(1, 1) == "#" then
    return src
  end
  src = util.uri_decode(src)
  local rel
  if src:sub(1, 1) == "/" then
    rel = normalize_rel(src)
  else
    rel = normalize_rel(util.relpath(util.join(base_dir, src), idx.root))
  end
  return "/__file/" .. util.uri_encode(rel)
end

local function media_tag(alt, src, base_dir, idx)
  -- src arrives HTML-escaped from inline(); recover quotes for the title.
  local raw = src:gsub("&quot;", '"')
  local path, title = raw:match("^(%S+)%s+\"(.-)\"$")
  path = path or raw
  local url = escape_html(file_url(unescape_amp(path), base_dir, idx))
  local ext = path:match("%.(%w+)$")
  ext = ext and ext:lower() or ""
  local title_attr = title and (' title="' .. escape_html(title) .. '"') or ""
  if audio_ext[ext] then
    return '<audio controls preload="metadata" src="' .. url .. '"' .. title_attr .. '></audio>'
  elseif video_ext[ext] then
    return '<video controls playsinline preload="metadata" src="' .. url .. '"' .. title_attr .. '></video>'
  end
  return '<img src="' .. url .. '" alt="' .. escape_html(alt) .. '"' .. title_attr .. ' loading="lazy">'
end

-- Expand `<!-- include: path -->` directives before rendering. Paths are
-- resolved against the including file and must stay inside the workspace.
local function expand_includes(content, base_dir, idx, depth, seen)
  local max_depth = config.get().preview_include_max_depth or 4
  if depth > max_depth then
    return "<!-- include depth limit reached -->"
  end

  local out = {}
  for _, line in ipairs(util.split_lines(content)) do
    local target = line:match("^%s*<!%-%-%s*include:%s*(.-)%s*%-%->%s*$")
    if target then
      local path = util.trim(target)
      if path == "" then
        out[#out + 1] = "Include error: empty directive"
      else
        local full = slashes(util.join(base_dir, path))
        local key = index.key(full)
        if not within_root(full, idx.root) then
          out[#out + 1] = "Include error: outside workspace: " .. path
        elseif seen[key] then
          out[#out + 1] = "Include error: loop: " .. path
        elseif not util.file_exists(full) then
          out[#out + 1] = "Include error: not found: " .. path
        else
          seen[key] = true
          local child_dir = vim.fn.fnamemodify(full, ":h")
          out[#out + 1] = expand_includes(util.read_file(full) or "", child_dir, idx, depth + 1, seen)
          seen[key] = nil
        end
      end
    else
      out[#out + 1] = line
    end
  end
  return table.concat(out, "\n")
end

-- Inline markup: code spans, math, wiki links, media, links, emoji, footnotes,
-- abbreviations, emphasis, highlight, super/subscript and bare URLs.
local function inline(text, idx, base_dir, footnotes, abbrs)
  local stored = {}
  local function protect(html)
    stored[#stored + 1] = html
    return "\0P" .. #stored .. "\0"
  end

  -- Protect code spans and inline math before any other processing. Inline
  -- code gets a quick language guess; unrecognised snippets stay plain.
  text = text:gsub("`([^`]+)`", function(code)
    local rendered = nil
    if config.get().preview_inline_code_highlight ~= "none" then
      rendered = highlight.inline(code)
    end
    return protect("<code>" .. (rendered or escape_html(code)) .. "</code>")
  end)
  text = text:gsub("%$([^$\n]+)%$", function(expr)
    return protect('<span class="math-inline">' .. escape_html(util.trim(expr)) .. "</span>")
  end)

  -- GitHub-style raw HTML (mark, details/summary, kbd, tables, ...) is
  -- whitelisted and protected before escaping; anything else stays escaped.
  text = raw_html.protect_tags(text, protect, function(src)
    return file_url(src, base_dir, idx)
  end)
  text = escape_html(text)

  -- Wiki links, resolved against the index when possible.
  text = text:gsub("%[%[([^%]]+)%]%]", function(raw)
    local parts = index.parse_link(raw)
    local base = parts.base
    local display = parts.alias or base
    local entry = idx and (idx.def_map[index.key(base)] or idx.alias_map[index.key(base)])
    if entry then
      return protect(
        '<a class="wiki" href="' .. escape_html(file_url(entry.rel, base_dir, idx)) .. '">'
          .. escape_html(display) .. "</a>"
      )
    end
    return protect('<span class="wiki unresolved">' .. escape_html(display) .. "</span>")
  end)

  -- Media before links so `![alt](src)` is not mistaken for a link.
  text = text:gsub("!%[([^%]]*)%]%(([^%)]+)%)", function(alt, src)
    return protect(media_tag(alt, src, base_dir, idx))
  end)
  text = text:gsub("%[([^%]]*)%]%(([^%)]+)%)", function(label, src)
    return protect(
      '<a href="' .. escape_html(file_url(unescape_amp(src), base_dir, idx)) .. '">' .. label .. "</a>"
    )
  end)
  text = text:gsub("<(https?://[^>]+)>", function(url)
    return protect('<a href="' .. url .. '">' .. url .. "</a>")
  end)
  text = text:gsub("(https?://[^%s%z<>%z]+)", function(url)
    return protect('<a href="' .. url .. '">' .. url .. "</a>")
  end)

  -- Footnote references: [^label]
  if footnotes then
    text = text:gsub("%[%^([^%]]+)%]", function(label)
      local number = footnotes.map[label]
      if not number then
        return "[^" .. label .. "]"
      end
      return protect(
        '<sup class="fnref"><a href="#fn-' .. number .. '" id="fnref-' .. number .. '">' .. number .. "</a></sup>"
      )
    end)
  end

  -- Abbreviations: *[HTML]: Hyper Text Markup Language
  for label, description in pairs(abbrs or {}) do
    text = text:gsub("%f[%w]" .. util.escape(label) .. "%f[%W]", function(match)
      return protect('<abbr title="' .. escape_html(description) .. '">' .. match .. "</abbr>")
    end)
  end

  -- Emoji short codes: :smile:, :+1:, :heart:
  text = text:gsub(":([%w%+%-][%w%+%-_]*):", function(name)
    local glyph = emojis[name:lower()]
    return glyph or (":" .. name .. ":")
  end)

  -- Emphasis and related inline extensions run on unprotected text only.
  text = text:gsub("%*%*([^%*]+)%*%*", "<strong>%1</strong>")
  text = text:gsub("__([^_]+)__", "<strong>%1</strong>")
  text = text:gsub("~~([^~]+)~~", "<del>%1</del>")
  text = text:gsub("==([^=]+)==", "<mark>%1</mark>")
  text = text:gsub("%^([^%^%s][^%^]*)%^", "<sup>%1</sup>")
  text = text:gsub("~([^~%s][^~]*)~", "<sub>%1</sub>")
  text = text:gsub("%*([^%*]+)%*", "<em>%1</em>")
  text = text:gsub("_([^_]+)_", "<em>%1</em>")

  text = text:gsub("%zP(%d+)%z", function(n)
    return stored[tonumber(n)] or ""
  end)
  return text
end

-- Classify a line into a block type for the block renderer.
local function block_kind(line)
  if line:match("^%s*$") then
    return "blank"
  end
  if line:match("^%s*%[[^%]]+%]%s*:") then
    return "ref"
  end
  local marker = line:match("^%s*(`+)") or line:match("^%s*(~+)")
  if marker and #marker >= 3 then
    return "fence"
  end
  if line:match("^%s*%$%$") then
    return "mathblock"
  end
  if line:match("^#+%s") then
    return "heading"
  end
  if line:match("^%s*%-%-%-+%s*$")
    or line:match("^%s*%*%*%*+%s*$")
    or line:match("^%s*___+%s*$") then
    return "hr"
  end
  if line:match("^%s*>") then
    return "quote"
  end
  if line:match("^%s*[-*+]%s+") then
    return "ul"
  end
  if line:match("^%s*%d+%.%s+") then
    return "ol"
  end
  if line:match("^%s*|") then
    return "table"
  end
  if line:match("^%s*:%s+") then
    return "dl"
  end
  if raw_html.line_tag(line) then
    return "htmlblock"
  end
  return "para"
end

local function split_row(line)
  local cells = {}
  local s = line:gsub("^%s*|", ""):gsub("|%s*$", "")
  for cell in s:gmatch("[^|]+") do
    cells[#cells + 1] = util.trim(cell)
  end
  return cells
end

local function is_separator_row(cells)
  if #cells == 0 then
    return false
  end
  for _, c in ipairs(cells) do
    if not c:match("^:?%-+:?$") then
      return false
    end
  end
  return true
end

-- GitHub-style heading anchor (kept in sync with TOC generation).
local function heading_slug(text)
  return util.heading_slug(text)
end

-- Parse `2,4-6` into a set of highlighted line numbers.
local function parse_hl(spec)
  local set = {}
  if not spec then
    return set
  end
  for part in spec:gmatch("[^,]+") do
    local from, to = part:match("^(%d+)%s*%-%s*(%d+)$")
    if from then
      for n = tonumber(from), tonumber(to) do
        set[n] = true
      end
    else
      local value = tonumber(util.trim(part))
      if value then
        set[value] = true
      end
    end
  end
  return set
end

local function render_markdown(content, idx, base_dir)
  local lines = util.split_lines(content)
  local slides = false

  -- Strip a leading YAML frontmatter block and look for slides mode.
  if lines[1] == "---" then
    local i = 2
    while i <= #lines and lines[i] ~= "---" do
      if lines[i]:match("^%s*foam_slides:%s*true%s*$")
        or lines[i]:match("^%s*slides:%s*true%s*$") then
        slides = true
      end
      i = i + 1
    end
    if i <= #lines then
      local rest = {}
      for j = i + 1, #lines do
        rest[#rest + 1] = lines[j]
      end
      lines = rest
    end
  end

  -- Collect footnote and abbreviation definitions before block rendering.
  local footnotes = { map = {}, items = {} }
  local abbrs = {}
  local heading_counts, heading_seen = {}, {}
  local kept = {}
  for _, line in ipairs(lines) do
    local fn_label, fn_text = line:match("^%s*%[%^([^%]]+)%]%s*:%s*(.-)%s*$")
    local abbr_label, abbr_text = line:match("^%s*%*%[([^%]]+)%]%s*:%s*(.-)%s*$")
    if fn_label then
      if not footnotes.map[fn_label] then
        footnotes.map[fn_label] = #footnotes.items + 1
        footnotes.items[#footnotes.items + 1] = { label = fn_label, text = fn_text }
      end
    elseif abbr_label then
      abbrs[abbr_label] = abbr_text
    else
      kept[#kept + 1] = line
    end
  end
  lines = kept

  local html = {}
  local function push(s)
    html[#html + 1] = s
  end

  local i, n = 1, #lines
  while i <= n do
    local kind = block_kind(lines[i])

    if kind == "blank" or kind == "ref" then
      i = i + 1

    elseif kind == "fence" then
      local marker, rest = lines[i]:match("^%s*(`+)(.*)$")
      if not marker then
        marker, rest = lines[i]:match("^%s*(~+)(.*)$")
      end
      local info = util.trim(rest)
      local lang = info:match("^([^%s{]+)") or ""
      local lower_lang = lang:lower()
      local hl_spec = info:match("{([^}]*)}")
      i = i + 1
      local code = {}
      local close = "^%s*" .. vim.pesc(marker) .. "%s*$"
      while i <= n and not lines[i]:match(close) do
        code[#code + 1] = lines[i]
        i = i + 1
      end
      i = i + 1 -- skip the closing fence, if present
      local body = table.concat(code, "\n")

      if lower_lang == "mermaid" then
        push('<div class="mermaid">' .. escape_html(body) .. "</div>")
      elseif lower_lang == "chart" then
        push(
          '<div class="chart"><canvas></canvas><script type="application/json">'
            .. escape_html(body) .. "</script></div>"
        )
      else
        local tokens = {}
        for word in info:gmatch("%S+") do
          tokens[#tokens + 1] = word:lower()
        end

        local run_marker = tostring(config.get().preview_code_run_marker or ""):lower()
        local runnable = false
        if run_marker ~= "" then
          for _, token in ipairs(tokens) do
            if token == run_marker then
              runnable = true
              break
            end
          end
        end

        local numbers = config.get().preview_code_line_numbers ~= false
        if vim.tbl_contains(tokens, "nonumbers") then
          numbers = false
        elseif vim.tbl_contains(tokens, "numbers") then
          numbers = true
        end

        local hlset = parse_hl(hl_spec)
        local highlighted = nil
        if config.get().preview_code_highlight ~= false and lang ~= "" then
          highlighted = highlight.lines(body, lang)
        end
        local rendered = {}
        for line_no, line in ipairs(code) do
          local line_html = highlighted and highlighted[line_no] or escape_html(line)
          rendered[#rendered + 1] = string.format(
            '<span class="code-line%s" data-line="%d">%s</span>',
            hlset[line_no] and " hl" or "",
            line_no,
            line_html
          )
        end
        push(
          '<pre class="foam-code' .. (numbers and " show-line-numbers" or "") .. '"'
            .. ' data-hl="' .. escape_html(hl_spec or "") .. '"'
            .. (runnable and ' data-runnable="true"' or "") .. ">"
            .. (runnable and '<button class="code-run" type="button">Run</button>' or "")
            .. '<code class="language-' .. escape_html(lang) .. '">'
            .. table.concat(rendered, "\n") .. "</code></pre>"
        )
      end

    elseif kind == "mathblock" then
      local first = lines[i]:match("^%s*%$%$(.*)$")
      i = i + 1
      local expr, closed = {}, false
      if first then
        local stripped = first:gsub("%s*%$%$$", "")
        closed = stripped ~= first
        first = stripped
        if util.trim(first) ~= "" then
          expr[#expr + 1] = first
        end
      end
      if not closed then
        while i <= n and not lines[i]:match("^%s*%$%$%s*$") do
          expr[#expr + 1] = lines[i]
          i = i + 1
        end
        if i <= n then
          i = i + 1
        end
      end
      push('<div class="math-block">' .. escape_html(table.concat(expr, "\n")) .. "</div>")

    elseif kind == "heading" then
      local hashes, text = lines[i]:match("^(#+)%s+(.-)%s*$")
      local level = math.min(#hashes, 6)
      local base = heading_slug(text)
      if base == "" then
        base = "section"
      end
      local slug = base
      if heading_seen[slug] then
        local n = heading_counts[base] or 1
        repeat
          slug = base .. "-" .. n
          n = n + 1
        until not heading_seen[slug]
        heading_counts[base] = n
      else
        heading_counts[base] = 1
      end
      heading_seen[slug] = true
      push(string.format('<h%d id="%s">%s</h%d>', level, slug, inline(text, idx, base_dir, footnotes, abbrs), level))
      i = i + 1

    elseif kind == "hr" then
      if slides then
        push("</section>\n<section>")
      else
        push("<hr>")
      end
      i = i + 1

    elseif kind == "quote" then
      local inner = {}
      local quote_start = i
      local first = lines[i]:gsub("^%s*>%s?", "")
      local alert_name = first:match("^%[!(%w+)%]%s*$")
      local alert = alert_name and alerts[alert_name:lower()]
      while i <= n and block_kind(lines[i]) == "quote" do
        local text = lines[i]:gsub("^%s*>%s?", "")
        if not (alert and i == quote_start) then
          inner[#inner + 1] = inline(text, idx, base_dir, footnotes, abbrs)
        end
        i = i + 1
      end
      if alert then
        push(
          '<div class="alert alert-' .. alert_name:lower() .. '"><div class="alert-title">'
            .. alert.icon .. " " .. alert.title .. "</div>"
            .. table.concat(inner, "<br>\n") .. "</div>"
        )
      else
        push("<blockquote>" .. table.concat(inner, "<br>\n") .. "</blockquote>")
      end

    elseif kind == "ul" or kind == "ol" then
      local tag = kind == "ol" and "ol" or "ul"
      local items = {}
      while i <= n and block_kind(lines[i]) == kind do
        local content = lines[i]:match(kind == "ol" and "^%s*%d+%.%s+(.*)$" or "^%s*[-*+]%s+(.*)$")
        local checked, rest = content:match("^%[([ xX])%]%s*(.*)$")
        if checked then
          items[#items + 1] = '<li class="task"><input type="checkbox" disabled'
            .. (checked:lower() == "x" and " checked" or "")
            .. "> " .. inline(rest, idx, base_dir, footnotes, abbrs) .. "</li>"
        else
          items[#items + 1] = "<li>" .. inline(content, idx, base_dir, footnotes, abbrs) .. "</li>"
        end
        i = i + 1
      end
      push("<" .. tag .. ">\n" .. table.concat(items, "\n") .. "\n</" .. tag .. ">")

    elseif kind == "table" then
      local header, rows = nil, {}
      while i <= n and block_kind(lines[i]) == "table" do
        local cells = split_row(lines[i])
        if not is_separator_row(cells) then
          if not header then
            header = cells
          else
            rows[#rows + 1] = cells
          end
        end
        i = i + 1
      end
      local out = { "<table>\n" }
      if header then
        out[#out + 1] = "<thead><tr>"
        for _, c in ipairs(header) do
          out[#out + 1] = "<th>" .. inline(c, idx, base_dir, footnotes, abbrs) .. "</th>"
        end
        out[#out + 1] = "</tr></thead>\n"
      end
      out[#out + 1] = "<tbody>\n"
      for _, row in ipairs(rows) do
        out[#out + 1] = "<tr>"
        for _, c in ipairs(row) do
          out[#out + 1] = "<td>" .. inline(c, idx, base_dir, footnotes, abbrs) .. "</td>"
        end
        out[#out + 1] = "</tr>\n"
      end
      out[#out + 1] = "</tbody></table>"
      push(table.concat(out, ""))

    elseif kind == "para" and i < n and block_kind(lines[i + 1]) == "dl" then
      local groups = {}
      while i <= n and block_kind(lines[i]) == "para" and i < n and block_kind(lines[i + 1]) == "dl" do
        local term = inline(lines[i], idx, base_dir, footnotes, abbrs)
        local defs = {}
        i = i + 1
        while i <= n and block_kind(lines[i]) == "dl" do
          local definition = lines[i]:match("^%s*:%s*(.*)$") or ""
          defs[#defs + 1] = "<dd>" .. inline(definition, idx, base_dir, footnotes, abbrs) .. "</dd>"
          i = i + 1
        end
        groups[#groups + 1] = "<dt>" .. term .. "</dt>" .. table.concat(defs, "")
      end
      push("<dl>\n" .. table.concat(groups, "\n") .. "\n</dl>")

    elseif kind == "htmlblock" then
      -- Keep raw HTML blocks verbatim (after sanitising each tag) so
      -- <details>/<summary> can wrap paragraphs and blank lines.
      local out = {}
      local depth = 0
      while i <= n do
        local line = lines[i]
        local name, closing = raw_html.line_tag(line)
        if name and raw_html.is_container(name) then
          depth = depth + (closing and -1 or 1)
        end
        out[#out + 1] = inline(line, idx, base_dir, footnotes, abbrs)
        i = i + 1
        if depth <= 0 then
          local next_kind = i <= n and block_kind(lines[i]) or "blank"
          if next_kind ~= "htmlblock" then
            break
          end
        end
      end
      push(table.concat(out, "\n"))

    else -- paragraph
      local para = {}
      while i <= n and block_kind(lines[i]) == "para" do
        para[#para + 1] = lines[i]
        i = i + 1
      end
      push("<p>" .. inline(table.concat(para, " "), idx, base_dir, footnotes, abbrs) .. "</p>")
    end
  end

  if #footnotes.items > 0 then
    local out = { '<section class="footnotes"><h2>Footnotes</h2><ol>' }
    for _, item in ipairs(footnotes.items) do
      local number = footnotes.map[item.label]
      out[#out + 1] = '<li id="fn-' .. number .. '">'
        .. inline(item.text, idx, base_dir, footnotes, abbrs)
        .. ' <a href="#fnref-' .. number .. '" class="fn-back">↩</a></li>'
    end
    out[#out + 1] = "</ol></section>"
    push(table.concat(out, ""))
  end

  local result = table.concat(html, "\n")
  if slides then
    result = "<section>" .. result .. "</section>"
  end
  return result, slides
end

-- ===========================================================================
-- HTTP server + browser page.
-- ===========================================================================

local function shell_html()
  local head_extra = assets.head_extra()

  local page = [=[
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Foam Preview</title>
  __HEAD__
<style>
  :root, [data-theme="github"] {
    color-scheme: light;
    --foam-bg: #ffffff; --foam-fg: #1f2328; --foam-muted: #57606a;
    --foam-border: #d0d7de; --foam-code-bg: #f6f8fa; --foam-link: #0969da;
    --foam-wiki: #8250df; --foam-error: #cf222e; --foam-hl-bg: #fff8c5;
    --foam-hl-bar: #d4a72c; --foam-btn-bg: #ffffff;
    --tok-keyword: #cf222e; --tok-string: #0a3069; --tok-number: #0550ae;
    --tok-comment: #6e7781; --tok-builtin: #8250df; --tok-function: #8250df;
    --tok-operator: #24292f; --tok-tag: #116329; --tok-attr: #0550ae;
    --tok-property: #0550ae;
    --foam-font: -apple-system, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    --foam-mono: ui-monospace, "Cascadia Mono", Consolas, monospace;
    --foam-width: 780px; --foam-pad: 32px 24px 120px;
  }
  [data-theme="github-dark"] {
    color-scheme: dark;
    --foam-bg: #0d1117; --foam-fg: #c9d1d9; --foam-muted: #8b949e;
    --foam-border: #30363d; --foam-code-bg: #161b22; --foam-link: #58a6ff;
    --foam-wiki: #d2a8ff; --foam-error: #ff7b72; --foam-hl-bg: #443d1a;
    --foam-hl-bar: #d4a72c; --foam-btn-bg: #161b22;
    --tok-keyword: #ff7b72; --tok-string: #a5d6ff; --tok-number: #79c0ff;
    --tok-comment: #8b949e; --tok-builtin: #d2a8ff; --tok-function: #d2a8ff;
    --tok-operator: #c9d1d9; --tok-tag: #7ee787; --tok-attr: #79c0ff;
    --tok-property: #79c0ff;
  }
  [data-theme="academic"] {
    color-scheme: light;
    --foam-bg: #fbf9f4; --foam-fg: #232323; --foam-muted: #666666;
    --foam-border: #d8d2c4; --foam-code-bg: #f2eee4; --foam-link: #7a3e00;
    --foam-wiki: #6a4b93; --foam-error: #b00020; --foam-hl-bg: #f7e8b0;
    --foam-hl-bar: #b8860b; --foam-btn-bg: #fffdf8;
    --foam-font: Georgia, "Times New Roman", "Songti SC", serif;
    --foam-width: 720px;
  }
  [data-theme="minimal"] {
    color-scheme: light;
    --foam-bg: #ffffff; --foam-fg: #222222; --foam-muted: #777777;
    --foam-border: #eaeaea; --foam-code-bg: #f7f7f7; --foam-link: #111111;
    --foam-wiki: #555555; --foam-error: #cc0000; --foam-hl-bg: #f0f0f0;
    --foam-hl-bar: #999999; --foam-btn-bg: #ffffff;
    --foam-width: 700px;
  }
  [data-theme="newspaper"] {
    color-scheme: light;
    --foam-bg: #f4f1ea; --foam-fg: #1a1a1a; --foam-muted: #555555;
    --foam-border: #b9b3a6; --foam-code-bg: #eae5d9; --foam-link: #143d6b;
    --foam-wiki: #5b3a78; --foam-error: #9b1c1c; --foam-hl-bg: #efe0a8;
    --foam-hl-bar: #8a6d1f; --foam-btn-bg: #fffdf7;
    --foam-font: Georgia, "Songti SC", serif;
    --foam-width: 760px;
  }
  body { margin: 0; background: var(--foam-bg); color: var(--foam-fg); font-family: var(--foam-font); }
  #content { max-width: var(--foam-width); margin: 0 auto; padding: var(--foam-pad); line-height: 1.65; font-size: 16px; }
  h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.5em 0 0.5em; }
  h1 { font-size: 1.9em; border-bottom: 1px solid var(--foam-border); padding-bottom: .3em; }
  h2 { font-size: 1.5em; border-bottom: 1px solid var(--foam-border); padding-bottom: .3em; }
  a { color: var(--foam-link); text-decoration: none; }
  a:hover { text-decoration: underline; }
  a.wiki { color: var(--foam-wiki); }
  a.wiki.unresolved, span.wiki.unresolved { color: var(--foam-error); border-bottom: 1px dashed var(--foam-error); }
  code { background: var(--foam-code-bg); padding: .15em .35em; border-radius: 4px; font-family: var(--foam-mono); font-size: .9em; }
  pre { background: var(--foam-code-bg); padding: 14px 16px; border-radius: 6px; overflow-x: auto; }
  pre code { background: none; padding: 0; }
  .foam-code .code-line { display: block; }
  .foam-code.show-line-numbers .code-line::before {
    content: attr(data-line); display: inline-block; width: 2.5em;
    margin-right: 1em; text-align: right; color: var(--foam-muted); user-select: none;
  }
  .foam-code .code-line.hl { background: var(--foam-hl-bg); box-shadow: inset 3px 0 var(--foam-hl-bar); margin: 0 -16px; padding: 0 16px; }
  .code-run { float: right; cursor: pointer; border: 1px solid var(--foam-border); background: var(--foam-btn-bg);
    color: var(--foam-fg); border-radius: 4px; font-size: .8em; padding: 2px 10px; }
  .code-run:hover { background: var(--foam-code-bg); }
  .math-block { overflow-x: auto; margin: 1em 0; }
  .mermaid { margin: 1em 0; text-align: center; }
  .chart { position: relative; height: 360px; margin: 1em 0; }
  .chart canvas { max-width: 100%; }
  li.task { list-style: none; margin-left: -1.2em; }
  li.task input { margin-right: .5em; }
  audio, video { max-width: 100%; margin: .5em 0; }
  .include-error { color: var(--foam-error); }
  sup, sub { font-size: .75em; line-height: 0; }
  sup.fnref a { text-decoration: none; }
  mark { background: var(--foam-hl-bg); color: var(--foam-fg); padding: 0 .2em; border-radius: 2px; }
  .tok-keyword { color: var(--tok-keyword); font-weight: 600; }
  .tok-string { color: var(--tok-string); }
  .tok-number { color: var(--tok-number); }
  .tok-comment { color: var(--tok-comment); font-style: italic; }
  .tok-builtin, .tok-function { color: var(--tok-builtin); }
  .tok-operator { color: var(--tok-operator); }
  .tok-tag { color: var(--tok-tag); font-weight: 600; }
  .tok-attr, .tok-property { color: var(--tok-attr); }
  details { margin: 1em 0; padding: 8px 12px; border: 1px solid var(--foam-border); border-radius: 6px; }
  summary { cursor: pointer; font-weight: 600; }
  details[open] summary { margin-bottom: .5em; }
  kbd { background: var(--foam-code-bg); border: 1px solid var(--foam-border); border-bottom-width: 2px;
    border-radius: 4px; padding: .1em .4em; font-family: var(--foam-mono); font-size: .85em; }
  abbr { border-bottom: 1px dotted var(--foam-muted); cursor: help; }
  dl { margin: 1em 0; }
  dt { font-weight: 600; margin-top: .8em; }
  dd { margin: .2em 0 .4em 1.5em; }
  .footnotes { margin-top: 3em; padding-top: 1em; border-top: 1px solid var(--foam-border); font-size: .9em; }
  .footnotes h2 { border: none; font-size: 1.2em; margin-top: 0; }
  .fn-back { text-decoration: none; }
  .alert { margin: 1em 0; padding: 12px 16px; border-left: 4px solid #0969da; border-radius: 6px; }
  .alert-title { font-weight: 600; margin-bottom: 4px; }
  .alert-note { border-color: #0969da; background: rgba(9,105,218,.08); }
  .alert-tip { border-color: #1a7f37; background: rgba(26,127,55,.08); }
  .alert-important { border-color: #8250df; background: rgba(130,80,223,.08); }
  .alert-warning { border-color: #bf8700; background: rgba(191,135,0,.10); }
  .alert-caution { border-color: #cf222e; background: rgba(207,34,46,.08); }
  blockquote { margin: 0; padding: 0 1em; color: var(--foam-muted); border-left: 4px solid var(--foam-border); }
  table { border-collapse: collapse; margin: 1em 0; width: 100%; }
  th, td { border: 1px solid var(--foam-border); padding: 6px 12px; text-align: left; }
  th { background: var(--foam-code-bg); }
  img { max-width: 100%; }
  hr { border: none; border-top: 1px solid var(--foam-border); margin: 2em 0; }
  body[data-slides="true"] { overflow: hidden; }
  body[data-slides="true"] #content { max-width: none; padding: 0; }
  .reveal .slides section { text-align: left; font-size: 1.1em; }
  #style-toggle { position: fixed; right: 16px; bottom: 16px; z-index: 30; cursor: pointer;
    background: var(--foam-btn-bg); color: var(--foam-fg); border: 1px solid var(--foam-border);
    border-radius: 6px; padding: 6px 12px; font-size: 13px; box-shadow: 0 2px 8px rgba(0,0,0,.12); }
  #style-panel { position: fixed; right: 16px; bottom: 56px; z-index: 31; width: 320px; max-height: 70vh;
    overflow: auto; box-sizing: border-box; padding: 12px; background: var(--foam-bg); color: var(--foam-fg);
    border: 1px solid var(--foam-border); border-radius: 8px; box-shadow: 0 8px 24px rgba(0,0,0,.18); }
  #style-panel[hidden] { display: none; }
  .style-head { display: flex; justify-content: space-between; align-items: center; font-weight: 600; margin-bottom: 8px; }
  .style-head button { border: none; background: none; color: var(--foam-muted); cursor: pointer; font-size: 18px; }
  #style-panel label { display: block; margin: 8px 0 4px; font-size: .85em; color: var(--foam-muted); }
  #style-panel select, #style-panel textarea { width: 100%; box-sizing: border-box; padding: 6px;
    background: var(--foam-code-bg); color: var(--foam-fg); border: 1px solid var(--foam-border); border-radius: 4px; }
  #style-panel textarea { min-height: 150px; font-family: var(--foam-mono); font-size: 12px; resize: vertical; }
  .style-actions { display: flex; gap: 6px; margin-top: 8px; }
  .style-actions button { flex: 1; cursor: pointer; padding: 5px 0; background: var(--foam-btn-bg);
    color: var(--foam-fg); border: 1px solid var(--foam-border); border-radius: 4px; font-size: 12px; }
  #style-status { margin-top: 6px; font-size: .8em; color: var(--foam-muted); }
</style>
</head>
<body>
<div id="content">Loading…</div>
<style id="foam-custom"></style>
<button id="style-toggle" type="button">Style</button>
<div id="style-panel" hidden>
  <div class="style-head"><span>Preview styles</span><button id="style-close" type="button">×</button></div>
  <label for="style-theme">Theme</label>
  <select id="style-theme"></select>
  <label for="style-css">Custom CSS</label>
  <textarea id="style-css" spellcheck="false" placeholder="/* overrides applied to the preview */"></textarea>
  <div class="style-actions">
    <button id="style-apply" type="button">Apply</button>
    <button id="style-save" type="button">Save</button>
    <button id="style-reset" type="button">Reset</button>
  </div>
  <div id="style-status"></div>
</div>
<script>
  let version = -1;
  let enhanced = true;
  let revealReady = false;

  function applyTheme(theme) {
    let resolved = theme;
    if (resolved === 'auto') {
      resolved = matchMedia('(prefers-color-scheme: dark)').matches ? 'github-dark' : 'github';
    }
    document.documentElement.dataset.theme = resolved;
  }

  function styleStatus(msg) {
    document.getElementById('style-status').textContent = msg;
  }

  async function loadStyle() {
    try {
      const r = await fetch('/__style');
      const d = await r.json();
      const select = document.getElementById('style-theme');
      select.innerHTML = d.themes.map(t => '<option value="' + t + '">' + t + '</option>').join('');
      select.value = d.theme;
      document.getElementById('style-css').value = d.css || '';
      document.getElementById('foam-custom').textContent = d.css || '';
      applyTheme(d.theme);
    } catch (e) {}
  }

  function enhance() {
    if (!enhanced) return;
    if (window.katex) {
      document.querySelectorAll('.math-inline').forEach(el => {
        if (el.dataset.done) return;
        try { katex.render(el.textContent, el, { throwOnError: false, displayMode: false }); el.dataset.done = '1'; } catch (e) {}
      });
      document.querySelectorAll('.math-block').forEach(el => {
        if (el.dataset.done) return;
        try { katex.render(el.textContent, el, { throwOnError: false, displayMode: true }); el.dataset.done = '1'; } catch (e) {}
      });
    }
    if (window.mermaid) {
      const nodes = document.querySelectorAll('.mermaid:not([data-done])');
      if (nodes.length) {
        mermaid.initialize({ startOnLoad: false, securityLevel: 'strict',
          theme: document.documentElement.dataset.theme === 'github-dark' ? 'dark' : 'default' });
        nodes.forEach(el => el.dataset.done = '1');
        mermaid.run({ nodes: Array.from(nodes) }).catch(() => {});
      }
    }
    if (window.Chart) {
      document.querySelectorAll('.chart:not([data-done])').forEach(el => {
        const cfg = el.querySelector('script[type="application/json"]');
        if (!cfg) return;
        el.dataset.done = '1';
        try { new Chart(el.querySelector('canvas'), JSON.parse(cfg.textContent)); } catch (e) {}
      });
    }
    if (document.body.dataset.slides === 'true' && window.Reveal) {
      if (!revealReady) {
        Reveal.initialize({ hash: true, slideNumber: true, transition: 'slide' });
        revealReady = true;
      }
    } else if (revealReady) {
      Reveal.destroy();
      revealReady = false;
    }
  }

  async function refresh() {
    try {
      const r = await fetch('/__content?t=' + Date.now());
      const d = await r.json();
      if (d.version !== version) {
        version = d.version;
        enhanced = d.enhanced !== false;
        document.body.dataset.slides = d.slides ? 'true' : 'false';
        document.getElementById('content').innerHTML = d.slides
          ? '<div class="reveal"><div class="slides">' + d.html + '</div></div>'
          : d.html;
        document.title = d.title + ' — Foam Preview';
        enhance();
      }
    } catch (e) {}
  }

  document.addEventListener('click', async e => {
    const btn = e.target.closest('.code-run');
    if (!btn) return;
    const code = btn.closest('pre').querySelector('code');
    const lang = (code.className.match(/language-([\w-]+)/) || [,''])[1].toLowerCase();
    const text = Array.from(code.querySelectorAll('.code-line')).map(l => l.textContent).join('\n');
    if (lang === 'js' || lang === 'javascript') {
      try { console.log(new Function(text)()); } catch (err) { alert(err); }
    } else {
      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = 'Copied';
        setTimeout(() => { btn.textContent = 'Run'; }, 1200);
      } catch (err) { alert('Clipboard unavailable'); }
    }
  });

  document.getElementById('style-toggle').addEventListener('click', () => {
    const panel = document.getElementById('style-panel');
    panel.hidden = !panel.hidden;
    if (!panel.hidden) loadStyle();
  });
  document.getElementById('style-close').addEventListener('click', () => {
    document.getElementById('style-panel').hidden = true;
  });
  document.getElementById('style-theme').addEventListener('change', e => {
    applyTheme(e.target.value);
    styleStatus('Theme applied (not saved)');
  });
  document.getElementById('style-apply').addEventListener('click', () => {
    applyTheme(document.getElementById('style-theme').value);
    document.getElementById('foam-custom').textContent = document.getElementById('style-css').value;
    styleStatus('Applied (not saved)');
  });
  document.getElementById('style-save').addEventListener('click', async () => {
    const theme = document.getElementById('style-theme').value;
    const css = document.getElementById('style-css').value;
    try {
      const r = await fetch('/__style', { method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ theme, css }) });
      const d = await r.json();
      styleStatus(d.saved ? 'Saved to preview.css' : 'Applied in memory only');
    } catch (e) { styleStatus('Save failed'); }
  });
  document.getElementById('style-reset').addEventListener('click', () => {
    document.getElementById('style-css').value = '';
    document.getElementById('foam-custom').textContent = '';
    document.getElementById('style-theme').value = 'auto';
    applyTheme('auto');
    styleStatus('Reset (not saved)');
  });

  loadStyle();
  refresh();
  setInterval(refresh, __MS__);
  window.addEventListener('load', enhance);
</script>
</body>
</html>
]=]

  return (page:gsub("__HEAD__", function()
    return head_extra
  end):gsub("__MS__", tostring(config.get().preview_refresh_ms or 400)))
end

local cached_json = nil

local function handle_file(path)
  local encoded = path:match("^/__file/(.*)$")
  if not encoded then
    return 404, "text/plain", "Not Found"
  end
  local rel = util.uri_decode(encoded)
  if rel:find("..", 1, true) then
    return 403, "text/plain", "Forbidden"
  end

  local idx = index.build()
  local full = slashes(util.join(idx.root, rel))
  if not within_root(full, idx.root) then
    return 403, "text/plain", "Forbidden"
  end
  local ext = full:match("%.(%w+)$")
  ext = ext and ext:lower() or ""
  if not file_mime[ext] then
    return 403, "text/plain", "Forbidden"
  end

  local f = io.open(full, "rb")
  if not f then
    return 404, "text/plain", "Not Found"
  end
  local data = f:read("*a")
  f:close()
  if not data then
    return 404, "text/plain", "Not Found"
  end
  return 200, file_mime[ext], data
end

-- Rebuild the rendered payload. This must run on the main loop because it uses
-- Neovim buffer APIs, which are unavailable inside libuv (fast) callbacks.
local function build_cache()
  local ok, payload = pcall(function()
    local bufnr = current_buf and vim.api.nvim_buf_is_valid(current_buf) and current_buf
      or vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(bufnr)
    local title = name ~= "" and vim.fn.fnamemodify(name, ":t:r") or "Untitled"
    local idx = index.build()
    local base_dir = name ~= "" and vim.fn.fnamemodify(slashes(name), ":h") or idx.root
    local content = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
    content = expand_includes(content, base_dir, idx, 0, {})
    local html, slides = render_markdown(content, idx, base_dir)

    version = version + 1
    return {
      version = version,
      title = title,
      html = html,
      slides = slides,
      enhanced = config.get().preview_enhanced ~= false,
    }
  end)
  if ok then
    cached_json = vim.json.encode(payload)
  else
    cached_json = vim.json.encode({
      version = version,
      title = "Error",
      html = "<p>Render failed</p>",
      slides = false,
      enhanced = false,
    })
  end
end

local function handle_style(method, body)
  if method == "GET" then
    return 200, "application/json", vim.json.encode({
      theme = style_state.theme,
      css = style_state.css,
      themes = style_themes,
    })
  elseif method == "POST" then
    local ok, data = pcall(vim.json.decode, body or "")
    if not ok or type(data) ~= "table" then
      return 400, "text/plain", "Invalid JSON"
    end
    local theme = tostring(data.theme or "auto")
    if not vim.tbl_contains(style_themes, theme) then
      return 400, "text/plain", "Unknown theme: " .. theme
    end
    local css = tostring(data.css or "")
    local saved, err = save_style(theme, css)
    return 200, "application/json", vim.json.encode({
      ok = true,
      saved = saved,
      error = err,
    })
  end
  return 405, "text/plain", "Method Not Allowed"
end

local function handle(method, path, body)
  local p = path:match("^([^?]*)") or path
  if p == "/__style" then
    return handle_style(method, body)
  end
  if method ~= "GET" then
    return 405, "text/plain", "Method Not Allowed"
  end
  if p == "/" or p == "" then
    return 200, "text/html", shell_html()
  elseif p == "/__content" then
    return 200, "application/json", cached_json
      or vim.json.encode({ version = version, title = "", html = "", slides = false })
  elseif p:match("^/__file/") then
    return handle_file(p)
  elseif p:match("^/__asset/") then
    local name = p:match("^/__asset/(.*)$")
    local data = name and assets.content(name) or nil
    if data then
      return 200, assets.mime(name), data
    end
    return 404, "text/plain", "Not Found"
  end
  return 404, "text/plain", "Not Found"
end

local function respond(client, status, ctype, body)
  local reason = status == 200 and "OK"
    or (status == 403 and "Forbidden" or (status == 404 and "Not Found" or "Error"))
  local text = ctype:match("^text/") or ctype == "application/json"
  local head = "HTTP/1.1 " .. status .. " " .. reason .. "\r\n"
    .. "Content-Type: " .. ctype .. (text and "; charset=utf-8" or "") .. "\r\n"
    .. "Content-Length: " .. #body .. "\r\n"
    .. "Cache-Control: no-store\r\n"
    .. "Connection: close\r\n"
    .. "\r\n"
  client:write(head .. body, function()
    clients[client] = nil
    client:close()
  end)
end

local function create_server()
  local srv = uv.new_tcp()
  local host = config.get().preview_host or "127.0.0.1"
  local port = config.get().preview_port or 0
  if srv:bind(host, port) ~= 0 then
    util.notify("Foam preview failed to bind " .. host .. ":" .. port, "ERROR")
    srv:close()
    return nil
  end
  srv:listen(128, function()
    local client = uv.new_tcp()
    srv:accept(client)
    clients[client] = true
    local buf = ""
    local answered = false
    client:read_start(function(err, chunk)
      if err or not chunk then
        clients[client] = nil
        client:close()
        return
      end
      if answered then
        return
      end
      buf = buf .. chunk
      local header_end = buf:find("\r\n\r\n", 1, true)
      if not header_end then
        return
      end
      local head = buf:sub(1, header_end - 1)
      local reqline = head:match("^(.-)\r?\n")
      if not reqline then
        return
      end
      local method, path = reqline:match("^(%S+)%s+(%S+)")
      if not method or not path then
        return
      end
      local length = tonumber(head:match("\r\nContent%-[Ll]ength:%s*(%d+)")) or 0
      local body = buf:sub(header_end + 4)
      if #body < length then
        return
      end
      body = body:sub(1, length)
      answered = true
      local status, ctype, response = handle(method, path, body)
      respond(client, status, ctype, response)
    end)
  end)
  return srv
end

-- ===========================================================================
-- Public API.
-- ===========================================================================

local function schedule_refresh()
  if refresh_timer then
    refresh_timer:close()
  end
  refresh_timer = vim.defer_fn(function()
    refresh_timer = nil
    build_cache()
  end, config.get().preview_refresh_ms or 400)
end

function M.url()
  if not server then
    return nil
  end
  local sock = server:getsockname()
  local host = config.get().preview_host or sock.addr or "127.0.0.1"
  return string.format("http://%s:%d/", host, sock.port)
end

function M.refresh()
  build_cache()
end

-- Render a Markdown string without starting the server. `opts.base_dir`
-- controls where `<!-- include: -->` and relative media paths resolve from.
function M.render(content, opts)
  opts = opts or {}
  local idx = index.build()
  local base_dir = opts.base_dir or idx.root
  local expanded = expand_includes(content or "", base_dir, idx, 0, {})
  return render_markdown(expanded, idx, base_dir)
end

function M.start()
  if server then
    return M.url()
  end
  current_buf = vim.api.nvim_get_current_buf()
  load_style()
  build_cache()
  assets.ensure()
  server = create_server()
  if not server then
    return nil
  end

  refresh_group = vim.api.nvim_create_augroup("FoamPreview", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWritePost" }, {
    group = refresh_group,
    buffer = current_buf,
    callback = schedule_refresh,
  })
  vim.api.nvim_create_autocmd("BufUnload", {
    group = refresh_group,
    buffer = current_buf,
    callback = M.stop,
  })

  local url = M.url()
  util.notify("Foam preview: " .. url, "INFO")
  pcall(util.open_url, url)
  return url
end

function M.stop()
  if refresh_group then
    vim.api.nvim_del_augroup_by_id(refresh_group)
    refresh_group = nil
  end
  if refresh_timer then
    refresh_timer:close()
    refresh_timer = nil
  end
  if server then
    for c in pairs(clients) do
      c:close()
    end
    clients = {}
    server:close()
    server = nil
  end
end

function M.toggle()
  if server then
    M.stop()
  else
    M.start()
  end
end

return M
