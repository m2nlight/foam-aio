local index = require("foam-aio.index")
local slash = require("foam-aio.slash")

local M = {}

-- Set when any external completion source is registered. Those engines handle
-- trigger characters themselves, so the built-in slash popup steps aside.
local external_source_registered = false
local nvim_cmp_registered = false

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

-- Resolve completion items and the 1-based replacement start for any Foam
-- context. Shared by omnifunc, nvim-cmp, and the blink.cmp source module.
function M.context(before, base)
  local text = before or ""
  local cmd_start, cmd_prefix = slash_context(text)
  if cmd_start then
    return { start = cmd_start, items = slash.items(cmd_prefix or ""), trigger = "/" }
  end
  local wiki_start = text:find("%[%[[^%]]*$")
  if wiki_start then
    return { start = wiki_start + 2, items = M.items(text:sub(wiki_start + 2)), trigger = "[[" }
  end
  local trigger = syntax_trigger(text)
  if trigger then
    return { start = #text - #trigger + 1, items = M.syntax_items(trigger), trigger = trigger }
  end
  local word = text:match("[%w_]+$") or ""
  return { start = #text - #word + 1, items = M.items(base or word), trigger = "" }
end

function M.mark_external_source()
  external_source_registered = true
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
-- <C-x><C-o> is fed after the TextChangedI callback finishes; calling
-- complete() directly from the callback is unreliable in several Neovim
-- builds. Markdown table cells use the same command context.
function M.auto_trigger_slash()
  if external_source_registered or vim.fn.pumvisible() ~= 0 then
    return
  end
  if vim.fn.mode():sub(1, 1) ~= "i" then
    return
  end
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  if not slash_context(line:sub(1, col)) then
    return
  end
  vim.schedule(function()
    if vim.fn.mode():sub(1, 1) ~= "i" or vim.fn.pumvisible() ~= 0 then
      return
    end
    local keys = vim.api.nvim_replace_termcodes("<C-x><C-o>", true, false, true)
    vim.api.nvim_feedkeys(keys, "n", false)
  end)
end

-- Optional nvim-cmp source. It is registered automatically when nvim-cmp is
-- available, and can also be attached manually to a custom cmp configuration.
function M.cmp_source()
  M.mark_external_source()
  return {
    get_trigger_characters = function()
      return { "[", "/", "=", "<", "`", "|", "$", "#", "-" }
    end,
    is_available = function()
      return vim.bo.filetype == "markdown"
    end,
    complete = function(_, params, callback)
      local col = params.context and params.context.cursor and params.context.cursor.col or 1
      local row = params.context and params.context.cursor and params.context.cursor.line or 0
      local text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1] or ""
      local info = M.context(text:sub(1, col - 1))
      local items = {}
      for _, item in ipairs(info.items) do
        local entry = vim.deepcopy(item)
        entry.textEdit = {
          newText = item.insertText or item.label,
          range = {
            start = { line = row, character = info.start - 1 },
            ["end"] = { line = row, character = col - 1 },
          },
        }
        items[#items + 1] = entry
      end
      callback({ items = items, isIncomplete = false })
    end,
  }
end

-- best-effort: register the Foam source with nvim-cmp and add it to the
-- configured source list without dropping the user's other sources.
function M.register_nvim_cmp()
  if nvim_cmp_registered then
    return
  end
  local ok, cmp = pcall(require, "cmp")
  if not ok or type(cmp) ~= "table" or type(cmp.register_source) ~= "function" then
    return
  end
  nvim_cmp_registered = true
  local was_registered = external_source_registered
  local source = M.cmp_source()
  if not pcall(cmp.register_source, "foam", source) then
    external_source_registered = was_registered
    return
  end

  local ok_sources, sources = pcall(function()
    if type(cmp.config) ~= "table" then
      return {}
    end
    if type(cmp.config.value) == "table" and type(cmp.config.value.sources) == "table" then
      return cmp.config.value.sources
    end
    if type(cmp.config.sources) == "function" then
      return cmp.config.sources()
    end
    if type(cmp.config.sources) == "table" then
      return cmp.config.sources
    end
    return {}
  end)
  if not ok_sources or type(sources) ~= "table" then
    sources = {}
  end
  for _, entry in ipairs(sources) do
    if type(entry) == "table" and entry.name == "foam" then
      return
    end
  end
  sources[#sources + 1] = { name = "foam" }
  pcall(cmp.setup, { sources = sources })
end

return M
