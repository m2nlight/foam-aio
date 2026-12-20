local index = require("foam-aio.index")
local slash = require("foam-aio.slash")

local M = {}

-- Set when the optional cmp source is created; cmp already handles trigger
-- characters, so the built-in slash popup should not compete with its UI.
local cmp_source_registered = false

-- Fallback LSP CompletionItemKind values when `vim.lsp.protocol` is absent.
local FALLBACK_KIND = {
  File = 17,
  Reference = 18,
  Snippet = 15,
}

local function kind_value(name)
  if vim.lsp and vim.lsp.protocol and vim.lsp.protocol.CompletionItemKind then
    return vim.lsp.protocol.CompletionItemKind[name] or FALLBACK_KIND[name] or 1
  end
  return FALLBACK_KIND[name] or 1
end

-- Common Markdown/HTML constructs offered when the cursor sits right after
-- their trigger. Longest trigger wins so ```mermaid beats ```.
local syntax_items = {
  { label = "==highlight==", insertText = "==highlight==", detail = "Markdown ==highlight==", trigger = "==" },
  { label = "<mark>text</mark>", insertText = "<mark>text</mark>", detail = "HTML mark", trigger = "<m" },
  { label = "<details>...", insertText = "<details>\n<summary>Summary</summary>\n\nContent\n\n</details>", detail = "GitHub collapsible section", trigger = "<d" },
  { label = "<sub>/<sup>", insertText = "<sub>subscript</sub>", detail = "HTML subscript", trigger = "<s" },
  { label = "```mermaid", insertText = "```mermaid\n\n```", detail = "Mermaid diagram", trigger = "```m" },
  { label = "```lang", insertText = "```lua\n\n```", detail = "Fenced code with language", trigger = "```" },
  { label = "| table |", insertText = "| Col 1 | Col 2 |\n| --- | --- |\n|  |  |", detail = "Markdown table", trigger = "|" },
  { label = "- [ ] task", insertText = "- [ ] ", detail = "Task list item", trigger = "- [" },
  { label = "> quote", insertText = "> ", detail = "Blockquote", trigger = ">" },
  { label = "$$ block math", insertText = "$$\n\n$$", detail = "Display math", trigger = "$$" },
  { label = "[^footnote]", insertText = "[^label]: footnote text", detail = "Footnote definition", trigger = "[^" },
  { label = "# heading", insertText = "# ", detail = "Heading", trigger = "#" },
  { label = "<!-- include -->", insertText = "<!-- include: path/to/note.md -->", detail = "Include another note", trigger = "<!--" },
}

local function syntax_trigger(before)
  local best = nil
  for _, item in ipairs(syntax_items) do
    if before:sub(-#item.trigger) == item.trigger then
      if not best or #item.trigger > #best then
        best = item.trigger
      end
    end
  end
  return best
end

function M.syntax_items(trigger)
  local items = {}
  for _, item in ipairs(syntax_items) do
    if trigger == nil or item.trigger == trigger then
      items[#items + 1] = {
        label = item.label,
        insertText = item.insertText,
        detail = item.detail,
        kind = kind_value("Snippet"),
        filterText = item.trigger,
      }
    end
  end
  return items
end

-- Collect LSP-shaped completion items for a given prefix.
function M.items(prefix)
  local needle = (prefix or ""):lower()
  local idx = index.build()
  local items = {}
  local seen = {}

  local function add(word, detail, kind_name)
    local k = word:lower()
    if seen[k] then
      return
    end
    seen[k] = true
    table.insert(items, {
      label = word,
      kind = kind_value(kind_name),
      detail = detail or "",
      insertText = word,
      filterText = word,
    })
  end

  for _, entry in ipairs(idx.entries) do
    local word = entry.title or entry.stem
    if word:lower():find(needle, 1, true) then
      add(word, entry.rel, "File")
    end
  end

  for label, entry in pairs(idx.def_map) do
    if label:find(needle, 1, true) then
      add(label, entry.rel, "Reference")
    end
  end

  table.sort(items, function(a, b)
    return a.label:lower() < b.label:lower()
  end)
  return items
end

-- Return the 1-based column of a slash command before the cursor and its
-- prefix. A command starts the line/cell or follows whitespace/a pipe, so
-- paths and URLs such as https://example.com/day are not treated as commands.
local function slash_context(before)
  local start = before:find("/[%w%+%-]*$")
  if not start then
    return nil
  end
  if start > 1 and not before:sub(start - 1, start - 1):match("[%s|]") then
    return nil
  end
  return start, before:sub(start + 1)
end

local function to_omnifunc(items)
  local result = {}
  for _, item in ipairs(items) do
    table.insert(result, {
      word = item.insertText or item.label,
      abbr = item.label,
      menu = item.detail,
      dup = 1,
    })
  end
  return result
end

-- Built-in omnifunc used by <C-x><C-o>.
function M.omnifunc(findstart, base)
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local before = line:sub(1, col)

  if findstart == 1 then
    local wiki_start = before:find("%[%[[^%]]*$")
    local cmd_start = slash_context(before)
    if wiki_start then
      -- Return the column right after "[[" so the completed word excludes it.
      return wiki_start + 1
    elseif cmd_start then
      return cmd_start - 1
    end
    local trigger = syntax_trigger(before)
    if trigger then
      return #before - #trigger
    end
    return -1
  end

  local cmd_start, cmd_prefix = slash_context(before)
  if cmd_start then
    return to_omnifunc(slash.items(cmd_prefix or ""))
  end
  if before:find("%[%[[^%]]*$") then
    return to_omnifunc(M.items(base))
  end
  local trigger = syntax_trigger(before)
  if trigger then
    return to_omnifunc(M.syntax_items(trigger))
  end

  return to_omnifunc(M.items(base))
end

-- Automatically open the built-in popup while a slash command is being typed.
-- TextChangedI calls this, so typing `/` immediately lists every slash command
-- without requiring <C-x><C-o>. Markdown table cells use the same context.
function M.auto_trigger_slash()
  if cmp_source_registered or vim.fn.pumvisible() == 1 then
    return
  end
  if vim.fn.mode():sub(1, 1) ~= "i" then
    return
  end
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local start, prefix = slash_context(line:sub(1, col))
  if not start then
    return
  end
  local matches = to_omnifunc(slash.items(prefix or ""))
  if #matches == 0 then
    return
  end
  pcall(vim.fn.complete, start, matches)
end

-- Optional nvim-cmp source. Attach it via:
--   cmp.setup({ sources = { { name = "foam" } } }) plus register this.
function M.cmp_source()
  cmp_source_registered = true
  return {
    get_trigger_characters = function()
      return { "[", "/", "=", "<", "`", "|", "$", "#", "-" }
    end,
    is_available = function()
      return vim.bo.filetype == "markdown"
    end,
    complete = function(_, params, callback)
      local col = params.context.cursor.col
      local line = params.context.cursor.line
      local text = vim.api.nvim_buf_get_lines(0, line, line + 1, false)[1] or ""
      local before = text:sub(1, col - 1)
      local cmd_start, cmd_prefix = slash_context(before)
      if cmd_start then
        return callback({ items = slash.items(cmd_prefix or ""), isIncomplete = false })
      end
      local start = before:find("%[%[[^%]]*$")
      if start then
        local prefix = before:sub(start + 2)
        return callback({ items = M.items(prefix), isIncomplete = false })
      end
      local trigger = syntax_trigger(before)
      if trigger then
        return callback({ items = M.syntax_items(trigger), isIncomplete = false })
      end
      callback({ isIncomplete = false })
    end,
  }
end

return M
