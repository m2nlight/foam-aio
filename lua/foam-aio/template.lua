local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")

local M = {}

local region_keys = {
  locale = { "locale", "region", "foam_locale" },
  date_format = { "date_format", "foam_date_format" },
  time_format = { "time_format", "foam_time_format" },
  datetime_format = { "datetime_format", "foam_datetime_format" },
  timezone = { "timezone", "foam_timezone" },
  week_start = { "week_start", "foam_week_start" },
}

local function region_from_frontmatter(frontmatter)
  local result = {}
  for field, names in pairs(region_keys) do
    for _, name in ipairs(names) do
      local value = frontmatter and frontmatter[name]
      if value ~= nil and value ~= "" then
        result[field] = value
        break
      end
    end
  end
  return result
end

local function global_region()
  local cfg = config.get()
  local result = {}
  for field in pairs(region_keys) do
    local value = cfg.region and cfg.region[field]
    if value == nil then
      value = cfg[field]
    end
    if value ~= nil and value ~= "" then
      result[field] = value
    end
  end
  return result
end

local function merge_region(...)
  local result = {}
  for i = 1, select("#", ...) do
    local source = select(i, ...)
    for key, value in pairs(source or {}) do
      if value ~= nil and value ~= "" then
        result[key] = value
      end
    end
  end
  return result
end

function M.region(opts)
  opts = opts or {}
  return merge_region(global_region(), opts.template, opts.buffer, opts.region)
end

-- Read region settings from the frontmatter of the current Markdown buffer.
function M.buffer_region(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return {}
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" or not util.has_ext(name, config.get().notes_extensions) then
    return {}
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local frontmatter = index.parse_frontmatter(table.concat(lines, "\n"))
  return region_from_frontmatter(frontmatter)
end

local function timezone_offset(timezone)
  if not timezone or timezone == "" then
    return 0
  end
  local lower = tostring(timezone):lower()
  if lower == "z" or lower == "utc" then
    return 0
  end
  local sign, hours, minutes = tostring(timezone):match("^([+-])(%d%d):?(%d%d)$")
  if sign then
    local offset = tonumber(hours) * 3600 + tonumber(minutes) * 60
    return sign == "-" and -offset or offset
  end
  return 0
end

local function format_stamp(pattern, stamp, region)
  local adjusted = stamp + timezone_offset(region.timezone)
  local locale = region.locale
  if not locale or locale == "" then
    return os.date(pattern, adjusted) or ""
  end
  local previous = os.setlocale(nil, "time")
  local ok = pcall(os.setlocale, locale, "time")
  local result = os.date(pattern, adjusted) or ""
  if ok then
    pcall(os.setlocale, previous, "time")
  end
  return result
end

-- Shift a date table by a whole number of days (using noon to avoid DST drift).
local function shift_days(base, days)
  local noon = os.time({
    year = base.year,
    month = base.month,
    day = base.day,
    hour = 12,
    min = 0,
    sec = 0,
  })
  return os.date("*t", noon + days * 86400)
end

-- ISO weekday numbers: Monday = 1 ... Sunday = 7.
local weekdays = {
  monday = 1, tuesday = 2, wednesday = 3, thursday = 4,
  friday = 5, saturday = 6, sunday = 7,
}

local function shift_months(base, months)
  local total = base.year * 12 + (base.month - 1) + months
  local year = math.floor(total / 12)
  local month = total % 12 + 1
  local dim = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  local leap = (year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0
  local last = month == 2 and leap and 29 or dim[month]
  return os.date("*t", os.time({
    year = year,
    month = month,
    day = math.min(base.day, last),
    hour = 12,
    min = 0,
    sec = 0,
  }))
end

-- Parse a date argument ("today", "yesterday", "tomorrow", weekday names,
-- "+N"/"-N" days, "+Nw"/"-Nw" weeks, "+Nm"/"-Nm" months, "+Ny"/"-Ny" years,
-- "YYYY-MM-DD") into a set of Foam-style date placeholders.
local function date_parts(arg, region)
  region = region or {}
  local text = util.trim(arg or "")
  local lower = text:lower()
  local t = os.date("*t")

  if text == "" or lower == "today" or lower == "day" then
    t = os.date("*t")
  elseif lower == "yesterday" then
    t = shift_days(t, -1)
  elseif lower == "tomorrow" then
    t = shift_days(t, 1)
  elseif weekdays[lower] then
    local week_start = tonumber(region.week_start) or 1
    local function ordered(iso)
      return ((iso - week_start + 7) % 7) + 1
    end
    local current = ordered(((t.wday + 5) % 7) + 1)
    local delta = (ordered(weekdays[lower]) - current + 7) % 7
    if delta == 0 then
      delta = 7 -- Foam's "next monday" means the following week
    end
    t = shift_days(t, delta)
  else
    local sign, amount, unit = lower:match("^([+-])(%d+)([dwmy])$")
    if sign then
      local n = tonumber(amount) * (sign == "-" and -1 or 1)
      if unit == "d" then
        t = shift_days(t, n)
      elseif unit == "w" then
        t = shift_days(t, n * 7)
      elseif unit == "m" then
        t = shift_months(t, n)
      else
        t = shift_months(t, n * 12)
      end
    elseif lower:match("^[+-]%d+$") then
      t = shift_days(t, tonumber(lower))
    else
      local year, month, day = text:match("^(%d+)%-(%d+)%-(%d+)$")
      if year and month and day then
        t = os.date("*t", os.time({
          year = tonumber(year),
          month = tonumber(month),
          day = tonumber(day),
          hour = 12,
          min = 0,
          sec = 0,
        }))
      end
    end
  end

  local stamp = os.time(t)
  local function format(pattern)
    return format_stamp(pattern, stamp, region)
  end
  return {
    YEAR = string.format("%04d", t.year),
    YEAR_SHORT = string.format("%02d", t.year % 100),
    MONTH = string.format("%02d", t.month),
    DATE = string.format("%02d", t.day),
    DAY_NAME_SHORT = format("%a"),
    DAY_NAME = format("%A"),
    MONTH_NAME = format("%B"),
    MONTH_NAME_SHORT = format("%b"),
    DATE_ISO = format("%Y-%m-%d"),
    DATE_FORMATTED = format(region.date_format or "%x"),
    TIME = format(region.time_format or "%X"),
    DATETIME = format(region.datetime_format or "%c"),
  }
end

-- Build the substitution context. Both brace-less and braced CURRENT_*
-- forms are supported so that existing Foam templates keep working.
local function make_context(title, date)
  return {
    ["$FOAM_TITLE"] = title or "",
    ["$FOAM_DATE_YEAR"] = date.YEAR,
    ["$FOAM_DATE_YEAR_SHORT"] = date.YEAR_SHORT,
    ["$FOAM_DATE_MONTH"] = date.MONTH,
    ["$FOAM_DATE_DATE"] = date.DATE,
    ["$FOAM_DATE_DAY_NAME_SHORT"] = date.DAY_NAME_SHORT,
    ["$FOAM_DATE_DAY_NAME"] = date.DAY_NAME,
    ["$FOAM_DATE_MONTH_NAME"] = date.MONTH_NAME,
    ["$FOAM_DATE_MONTH_NAME_SHORT"] = date.MONTH_NAME_SHORT,
    ["$FOAM_DATE_ISO"] = date.DATE_ISO,
    ["$FOAM_DATE_FORMATTED"] = date.DATE_FORMATTED,
    ["$FOAM_TIME"] = date.TIME,
    ["$FOAM_DATETIME"] = date.DATETIME,
    ["${CURRENT_YEAR}"] = date.YEAR,
    ["${CURRENT_MONTH}"] = date.MONTH,
    ["${CURRENT_DATE}"] = date.DATE,
    ["${CURRENT_DAY_NAME_SHORT}"] = date.DAY_NAME_SHORT,
    ["${CURRENT_DAY_NAME}"] = date.DAY_NAME,
    ["${CURRENT_DATE_FORMATTED}"] = date.DATE_FORMATTED,
    ["${CURRENT_TIME}"] = date.TIME,
    ["${CURRENT_DATETIME}"] = date.DATETIME,
    ["$CURRENT_YEAR"] = date.YEAR,
    ["$CURRENT_MONTH"] = date.MONTH,
    ["$CURRENT_DATE"] = date.DATE,
    ["$CURRENT_DAY_NAME_SHORT"] = date.DAY_NAME_SHORT,
    ["$CURRENT_DAY_NAME"] = date.DAY_NAME,
    ["$CURRENT_DATE_FORMATTED"] = date.DATE_FORMATTED,
    ["$CURRENT_TIME"] = date.TIME,
    ["$CURRENT_DATETIME"] = date.DATETIME,
  }
end

local function replacement(value)
  return tostring(value or ""):gsub("%%", "%%%%")
end

-- Replace every supported placeholder in `text`, longest keys first so that
-- prefixed placeholders (e.g. `$FOAM_DATE_YEAR_SHORT`) win over their prefix.
function M.substitute(text, context)
  local result = tostring(text or "")
  local keys = {}
  for key in pairs(context or {}) do
    table.insert(keys, key)
  end
  table.sort(keys, function(a, b)
    return #a > #b
  end)
  for _, key in ipairs(keys) do
    local safe_value = replacement(context[key])
    result = result:gsub(util.escape(key), safe_value)
  end
  return result
end

-- Remove the `foam_template` configuration block from a template body so that
-- only the actual note frontmatter and content remain.
local function strip_config_frontmatter(content)
  local text = tostring(content or ""):gsub("\r\n", "\n")
  if text:sub(1, 4) ~= "---\n" then
    return text
  end
  local _, finish = text:find("\n---\n", 4, true)
  if not finish then
    return text
  end
  local block = text:sub(5, finish - 1)
  if not block:find("foam_template:", 1, true) then
    return text
  end
  return text:sub(finish + 1):gsub("^\n+", "")
end

local function template_from_content(name, content, path)
  local frontmatter = index.parse_frontmatter(content)
  return {
    path = path,
    name = name,
    title = frontmatter["foam_template.description"] or name,
    description = frontmatter["foam_template.description"] or "",
    filepath = frontmatter["foam_template.filepath"],
    region = region_from_frontmatter(frontmatter),
    body = strip_config_frontmatter(content),
  }
end

function M.list_templates()
  local root = index.find_root()
  local dir = util.join(root, config.get().templates_dir)
  local templates = {}
  if not util.is_dir(dir) then
    return templates
  end

  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:lower():match("%.md$") then
      local path = util.join(dir, name)
      local content = util.read_file(path) or ""
      table.insert(templates, template_from_content(name, content, path))
    end
  end

  table.sort(templates, function(a, b)
    return a.name:lower() < b.name:lower()
  end)
  return templates
end

local function is_daily(template)
  local name = (template.name or ""):lower()
  local filepath = (template.filepath or ""):lower()
  local body = (template.body or ""):lower()
  return name:find("daily", 1, true)
    or filepath:find("daily", 1, true)
    or body:find("type:%s*daily%-note")
end

function M.find_daily()
  for _, template in ipairs(M.list_templates()) do
    if is_daily(template) then
      return template
    end
  end
  return nil
end

local function builtin_template(name)
  for _, entry in ipairs(config.default_templates or {}) do
    if entry.name == name then
      return template_from_content(name, entry.content or "")
    end
  end
  return nil
end

function M.find_new()
  local templates = M.list_templates()
  for _, template in ipairs(templates) do
    if (template.name or ""):lower():find("new%-note", 1, true) then
      return template
    end
  end
  for _, template in ipairs(templates) do
    if not is_daily(template) then
      return template
    end
  end
  return builtin_template("new-note.md") or templates[1]
end

local function split_body(text)
  local lines = {}
  for line in tostring(text or ""):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines
end

local function frontmatter_close(lines)
  if not lines[1] or not lines[1]:match("^%s*---%s*$") then
    return nil
  end
  for i = 2, #lines do
    if lines[i]:match("^%s*---%s*$") then
      return i
    end
  end
  return nil
end

local function has_frontmatter_key(lines, close, key)
  for i = 2, close - 1 do
    if lines[i]:match("^%s*" .. key .. "%s*:") then
      return true
    end
  end
  return false
end

local function yaml_value(value)
  local text = tostring(value or "")
  if text == "" then
    return '""'
  end
  if text:find("[\r\n]") or text:find('"') then
    return '"' .. text:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
  end
  if text:match("^%s") or text:match("%s$") or text:find(": ")
    or text:find(" #") or text:match("^[%[%]{}&*!|>'\"%%@`]") then
    return '"' .. text .. '"'
  end
  return text
end

local function ensure_frontmatter(body, title, date_iso)
  local lines = split_body(body)
  local close = frontmatter_close(lines)
  local title_line = "title: " .. yaml_value(title)
  local date_line = "date: " .. yaml_value(date_iso)
  local tags_line = "tags: none"

  if close then
    local additions = {}
    if not has_frontmatter_key(lines, close, "title") then
      additions[#additions + 1] = title_line
    end
    if not has_frontmatter_key(lines, close, "date") then
      additions[#additions + 1] = date_line
    end
    if not has_frontmatter_key(lines, close, "tags") then
      additions[#additions + 1] = tags_line
    end
    for i = #additions, 1, -1 do
      table.insert(lines, close, additions[i])
    end
  else
    local merged = { "---", title_line, date_line, tags_line, "---", "" }
    for _, line in ipairs(lines) do
      merged[#merged + 1] = line
    end
    lines = merged
  end
  return table.concat(lines, "\n")
end

function M.create(template, opts)
  if not template then
    util.notify("No template provided", "ERROR")
    return nil
  end

  opts = opts or {}
  local root = index.find_root()
  local region = M.region({
    template = template.region,
    buffer = M.buffer_region(),
    region = opts.region,
  })
  local date = date_parts(opts.date, region)
  local title = util.trim(opts.title)
  if title == "" then
    title = date.YEAR .. "-" .. date.MONTH .. "-" .. date.DATE
  end
  local context = make_context(title, date)

  local target_filepath = util.trim(template.filepath)
  if target_filepath == "" then
    target_filepath = "/notes/" .. date.YEAR .. "/" .. date.MONTH .. "/$FOAM_TITLE.md"
  end
  target_filepath = M.substitute(target_filepath, context):gsub("^/+", "")
  local target = util.join(root, target_filepath)

  if util.file_exists(target) then
    if opts.open ~= false then
      vim.cmd("edit " .. vim.fn.fnameescape(target))
    end
    util.notify("Note already exists: " .. util.relpath(target, root), "INFO")
    return target
  end

  local body = M.substitute(template.body or "", context)
  if not body:match("\n$") then
    body = body .. "\n"
  end
  body = ensure_frontmatter(body, title, context["$FOAM_DATE_ISO"])
  util.write_file(target, body)
  index.invalidate()
  if opts.open ~= false then
    vim.cmd("edit " .. vim.fn.fnameescape(target))
  end
  return target
end

-- Turn a wiki-link title into a portable, filesystem-safe file name.
function M.safe_name(value)
  local name = util.trim(tostring(value or ""))
  name = name:gsub('[%c<>:"/\\|?*]', "-")
  name = name:gsub("%s+", " "):gsub("%-+", "-")
  name = name:gsub("^%s*%-+%s*", ""):gsub("%s*%-+%s*$", "")
  if name == "" then
    name = "Untitled"
  end
  return name
end

-- Create a note for an unresolved wiki link. Templates decide the location
-- when available; otherwise a note is placed in notes/ under the workspace.
function M.create_from_title(title, opts)
  local name = M.safe_name(title)
  local note_template = M.find_new()
  if note_template then
    return M.create(note_template, { title = name, open = opts and opts.open })
  end

  local root = index.find_root()
  local target = util.join(root, "notes", name .. ".md")
  if not util.file_exists(target) then
    local date = date_parts(nil, M.region({}))
    local context = make_context(title, date)
    local body = ensure_frontmatter(
      "# " .. util.trim(title or name) .. "\n",
      title,
      context["$FOAM_DATE_ISO"]
    )
    util.write_file(target, body)
    index.invalidate()
  end
  return target
end

function M.new_note(title, template_name)
  local template
  if template_name and template_name ~= "" then
    for _, candidate in ipairs(M.list_templates()) do
      if candidate.name:lower():find(template_name:lower(), 1, true) then
        template = candidate
        break
      end
    end
  else
    template = M.find_new()
  end

  if not template then
    util.notify("No note template found in " .. config.get().templates_dir, "ERROR")
    return nil
  end

  title = util.trim(title)
  if title == "" then
    title = util.trim(vim.fn.input("Foam note title: "))
  end
  if title == "" then
    return nil
  end

  return M.create(template, { title = title })
end

function M.daily(date_arg)
  local template = M.find_daily()
  if not template then
    util.notify("No daily-note template found in " .. config.get().templates_dir, "ERROR")
    return nil
  end
  local region = M.region({ template = template.region, buffer = M.buffer_region() })
  local date = date_parts(date_arg, region)
  local title = date.YEAR .. "-" .. date.MONTH .. "-" .. date.DATE
  return M.create(template, { title = title, date = date_arg })
end

return M
