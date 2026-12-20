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

local function remove_command_text(word)
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local before = line:sub(1, col)
  if before:sub(-#word) ~= word then
    return
  end
  local remainder = before:sub(1, #before - #word) .. line:sub(col + 1)
  vim.api.nvim_set_current_line(remainder)
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], #before - #word })
end

function M.run(command)
  if not command or busy then
    return
  end
  busy = true
  vim.schedule(function()
    busy = false
    remove_command_text(command.name)
    template.daily(command.date)
  end)
end

-- Called from TextChangedI: a slash command on its own line runs itself.
function M.execute()
  M.run(M.match(vim.api.nvim_get_current_line()))
end

function M.run_name(name)
  M.run(from_name(name))
end

return M
