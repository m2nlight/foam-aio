local util = require("foam-aio.util")
local template = require("foam-aio.template")

local M = {}

local busy = false

local weekdays = {
  "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
}

local units = {
  d = "day", w = "week", m = "month", y = "year",
}

local function relative_command(sign, amount, unit)
  local count = tonumber(amount) or 1
  local suffix = unit or "d"
  local label = units[suffix] or suffix
  return {
    name = "/" .. sign .. count .. suffix,
    date = sign .. count .. suffix,
    description = (sign == "+" and "In " or "") .. count .. " " .. label
      .. (count == 1 and "" or "s") .. (sign == "-" and " ago" or ""),
  }
end

local function default_commands()
  local list = {
    { name = "/day", date = "today", description = "Today's daily note (alias of /today)" },
    { name = "/today", date = "today", description = "Today's daily note" },
    { name = "/tomorrow", date = "tomorrow", description = "Tomorrow's daily note" },
    { name = "/yesterday", date = "yesterday", description = "Yesterday's daily note" },
  }
  for _, day in ipairs(weekdays) do
    list[#list + 1] = {
      name = "/" .. day,
      date = day,
      description = "Next " .. day .. "'s daily note",
    }
  end
  for _, sign in ipairs({ "+", "-" }) do
    for _, unit in ipairs({ "d", "w", "m", "y" }) do
      list[#list + 1] = relative_command(sign, 1, unit)
    end
  end
  return list
end

M.commands = default_commands()

local function normalize(name)
  local text = util.trim(name or ""):lower()
  if text:sub(1, 1) ~= "/" then
    text = "/" .. text
  end
  return text
end

local function from_name(name)
  local text = normalize(name)
  for _, command in ipairs(M.commands) do
    if command.name == text then
      return command
    end
  end
  local sign, amount, unit = text:match("^/([+-])(%d+)([dwmy])$")
  if sign and tonumber(amount) <= 999 then
    return relative_command(sign, tonumber(amount), unit)
  end
  return nil
end

function M.match(line)
  return from_name(util.trim(line))
end

function M.items(prefix)
  local needle = util.trim(prefix or ""):lower()
  local seen, items = {}, {}

  local function add(command)
    if seen[command.name] then
      return
    end
    seen[command.name] = true
    table.insert(items, {
      label = command.name,
      insertText = command.name,
      filterText = command.name,
      detail = command.description,
      kind = 17, -- CompletionItemKind.File
    })
  end

  -- Dynamic offsets: /+3 suggests /+3d, /+3w, /+3m, /+3y.
  local sign, amount, unit = needle:match("^([+-])(%d*)([dwmy]?)$")
  if sign then
    local count = amount == "" and 1 or tonumber(amount)
    if count <= 999 then
      if unit == "" then
        for _, candidate in ipairs({ "d", "w", "m", "y" }) do
          add(relative_command(sign, count, candidate))
        end
      else
        add(relative_command(sign, count, unit))
      end
    end
  end

  for _, command in ipairs(M.commands) do
    if command.name:find(needle, 1, true) then
      add(command)
    end
  end

  table.sort(items, function(a, b)
    return a.label < b.label
  end)
  return items
end

local function unescaped_pipes(line)
  local positions = {}
  local escaped = false
  for i = 1, #line do
    local char = line:sub(i, i)
    if escaped then
      escaped = false
    elseif char == "\\" then
      escaped = true
    elseif char == "|" then
      positions[#positions + 1] = i
    end
  end
  return positions
end

local function cell_bounds(line, col)
  if not line:match("^%s*|") then
    return 1, #line
  end
  local left, right = 1, #line
  for _, pos in ipairs(unescaped_pipes(line)) do
    if pos <= col then
      left = pos + 1
    else
      right = pos - 1
      break
    end
  end
  return left, right
end

-- Find a complete slash command occupying its own line or table cell. The
-- cursor must sit at the end of the command so partially typed names do not
-- create notes while completion is still running.
local function command_span(line, col)
  local cell_start, cell_end = cell_bounds(line, col)
  local before = line:sub(cell_start, math.min(col, cell_end)):gsub("%s+$", "")
  local relative = before:find("/[%w%+%-]*$")
  if not relative then
    return nil
  end
  if before:sub(1, relative - 1):match("%S") then
    return nil
  end
  local start = cell_start + relative - 1
  local finish = cell_start + #before - 1
  if line:sub(finish + 1, cell_end):match("%S") then
    return nil
  end
  local command = from_name(line:sub(start, finish))
  if not command then
    return nil
  end
  return { command = command, start = start, finish = finish }
end

local function remove_command_text(span)
  local line = vim.api.nvim_get_current_line()
  if span.finish < span.start or span.start > #line then
    return
  end
  local finish = math.min(span.finish, #line)
  local remainder = line:sub(1, span.start - 1) .. line:sub(finish + 1)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  vim.api.nvim_set_current_line(remainder)
  vim.api.nvim_win_set_cursor(0, { row, math.min(span.start - 1, #remainder) })
end

function M.run(command, span)
  if not command or busy then
    return
  end
  busy = true
  if span then
    remove_command_text(span)
  end
  vim.schedule(function()
    busy = false
    template.daily(command.date)
  end)
end

-- Called from TextChangedI: a slash command on its own line or in a Markdown
-- table cell runs itself once fully typed.
function M.execute()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local span = command_span(line, col)
  if span then
    M.run(span.command, span)
  end
end

function M.run_name(name)
  M.run(from_name(name))
end

return M
