-- Lightweight in-process LSP client that exposes Foam's index to the standard
-- `vim.lsp.buf.*` commands, so the usual LSP keybindings (definition, hover,
-- references, rename, formatting, document symbols) work on Markdown buffers
-- without a real language server or any external process.
--
-- The client answers requests synchronously by reading the in-memory index and
-- the current buffer; `cmd` returns a fake process handle as documented in
-- |vim.lsp.start_client|.

local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")
local format = require("foam-aio.format")
local template = require("foam-aio.template")

local M = {}

local client_id = nil

-- LSP has no "Heading" SymbolKind; use a stable, neutral marker so outline UIs
-- still render heading names correctly.
local symbol_kind = {
  file = 1,
  heading = 15, -- String
}
if vim.lsp and vim.lsp.protocol and vim.lsp.protocol.SymbolKind then
  symbol_kind.file = vim.lsp.protocol.SymbolKind.File or 1
end

-- ---------------------------------------------------------------------------
-- Position and location helpers. The client is negotiated with
-- `positionEncoding = "utf-8"`, so LSP `character` values are byte offsets that
-- map directly onto Lua string indices.
-- ---------------------------------------------------------------------------

local function textdoc_uri(params)
  return params and params.textDocument and params.textDocument.uri
end

local function uri_bufnr(uri)
  if not uri then
    return nil
  end
  local ok, bufnr = pcall(vim.uri_to_bufnr, uri)
  if ok then
    return bufnr
  end
  return nil
end

local function position_of(params)
  local pos = params and params.position or {}
  return pos.line or 0, pos.character or 0
end

local function location_for_path(path, line, character)
  return {
    uri = vim.uri_from_fname(path),
    range = {
      start = { line = line or 0, character = character or 0 },
      ["end"] = { line = line or 0, character = character or 0 },
    },
  }
end

-- Return the wiki-link body at (row, character), plus its start/end columns
-- (1-indexed, inclusive end), or nil.
local function link_at(bufnr, row, character)
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local col = character + 1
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
    if col >= start_index and col <= close_start + 1 then
      return line:sub(open_end + 1, close_start - 1), start_index, close_start + 1
    end
    pos = close_start + 2
  end
  return nil
end

-- ---------------------------------------------------------------------------
-- Request handlers. Each returns the LSP result value, or nil.
-- ---------------------------------------------------------------------------

local function definition(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local row, character = position_of(params)
  local source = index.entry_for_buf(bufnr)
  local raw = link_at(bufnr, row, character)
  if raw then
    local target, parts = index.resolve_link(raw, source)
    if target then
      return location_for_path(target.path)
    end
    if config.get().create_missing_note ~= false and parts and parts.base ~= "" then
      local base = parts.base
      if not base:match("^%a[%w+.-]+:") and not base:match("^//") then
        local created = template.create_from_title(base, { open = false })
        if created then
          return location_for_path(created)
        end
      end
    end
    return nil
  end

  -- Fall back to a reference-style definition on the cursor's line.
  if source then
    for _, def in ipairs(source.definitions) do
      if def.lnum == row + 1 and def.entry then
        return location_for_path(def.entry.path)
      end
    end
  end
  return nil
end

local function references(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local row, character = position_of(params)
  local source = index.entry_for_buf(bufnr)
  local raw = link_at(bufnr, row, character)
  local target = raw and index.resolve_link(raw, source) or source
  if not target then
    return nil
  end

  local idx = index.build()
  local results = {}
  for _, link in ipairs(idx.backlinks[index.key(target.path)] or {}) do
    results[#results + 1] = location_for_path(link.source.path, link.lnum - 1, 0)
  end
  return results
end

local function hover(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local row, character = position_of(params)
  local source = index.entry_for_buf(bufnr)
  local raw = link_at(bufnr, row, character)
  if raw then
    local target = index.resolve_link(raw, source)
    if target then
      return { contents = { kind = "markdown", value = "**" .. (target.title or target.stem) .. "**\n\n`" .. target.rel .. "`" } }
    end
    return { contents = { kind = "markdown", value = "Unresolved wiki link: `" .. raw .. "`" } }
  end
  if source then
    local lines = { "**" .. (source.title or source.stem) .. "**", "`" .. source.rel .. "`" }
    if #source.tags > 0 then
      lines[#lines + 1] = "tags: " .. table.concat(source.tags, ", ")
    end
    return { contents = { kind = "markdown", value = table.concat(lines, "\n\n") } }
  end
  return nil
end

local function rename(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local current = index.entry_for_buf(bufnr)
  local new_name = util.trim(params and params.newName or "")
  if not current or new_name == "" then
    return nil
  end

  local new_path, err = index.rename_entry(current, new_name)
  if not new_path then
    util.notify(err or "Rename failed", "ERROR")
    return nil
  end
  local loaded_resources = package.loaded["foam-aio.resources"]
  if loaded_resources then
    loaded_resources.invalidate()
  end

  if vim.api.nvim_get_current_buf() == bufnr then
    vim.api.nvim_buf_set_name(bufnr, new_path)
    vim.cmd("edit!")
  end
  -- The rename is applied directly (files already rewritten on disk), so the
  -- client has nothing further to apply.
  return { changes = {} }
end

local function formatting(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local formatted = format.format_lines(lines)
  if table.concat(lines, "\n") == table.concat(formatted, "\n") then
    return {}
  end

  local end_line = #lines > 0 and (#lines - 1) or 0
  local end_char = #lines > 0 and #lines[#lines] or 0
  return {
    {
      range = {
        start = { line = 0, character = 0 },
        ["end"] = { line = end_line, character = end_char },
      },
      newText = table.concat(formatted, "\n"),
    },
  }
end

local function document_symbols(params)
  local bufnr = uri_bufnr(textdoc_uri(params))
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local symbols = {}
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for lnum, line in ipairs(lines) do
    local hashes, heading = line:match("^(#+)%s*(.-)%s*$")
    if hashes and heading ~= "" then
      local range = {
        start = { line = lnum - 1, character = 0 },
        ["end"] = { line = lnum - 1, character = #line },
      }
      symbols[#symbols + 1] = {
        name = heading,
        kind = symbol_kind.heading,
        range = range,
        selectionRange = range,
      }
    end
  end
  return symbols
end

local function workspace_symbols(params)
  local query = util.trim(params and params.query or ""):lower()
  local idx = index.build()
  local results = {}
  for _, entry in ipairs(idx.entries) do
    local name = entry.title or entry.stem
    if query == "" or name:lower():find(query, 1, true) then
      results[#results + 1] = {
        name = name,
        kind = symbol_kind.file,
        location = {
          uri = vim.uri_from_fname(entry.path),
          range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
        },
      }
    end
  end
  return results
end

local function dispatch(method, params)
  if method == "textDocument/definition"
    or method == "textDocument/declaration"
    or method == "textDocument/typeDefinition"
    or method == "textDocument/implementation" then
    return definition(params)
  elseif method == "textDocument/references" then
    return references(params)
  elseif method == "textDocument/hover" then
    return hover(params)
  elseif method == "textDocument/rename" then
    return rename(params)
  elseif method == "textDocument/formatting" then
    return formatting(params)
  elseif method == "textDocument/documentSymbol" then
    return document_symbols(params)
  elseif method == "workspace/symbol" then
    return workspace_symbols(params)
  end
  return nil
end

local function server_capabilities()
  return {
    positionEncoding = "utf-8",
    textDocumentSync = 0, -- None: buffers are read on demand
    definitionProvider = true,
    declarationProvider = true,
    implementationProvider = true,
    typeDefinitionProvider = true,
    referencesProvider = true,
    hoverProvider = true,
    documentFormattingProvider = true,
    renameProvider = true,
    documentSymbolProvider = true,
    workspaceSymbolProvider = true,
  }
end

local function handle_request(method, params, handler)
  if method == "initialize" then
    handler(nil, { capabilities = server_capabilities() })
    return
  end
  if method == "shutdown" then
    handler(nil, nil)
    return
  end
  local ok, result = pcall(dispatch, method, params)
  if ok then
    handler(nil, result)
  else
    handler({ code = -32603, message = "foam-aio: " .. tostring(result) }, nil)
  end
end

local function fake_process()
  return {
    request = handle_request,
    notify = function() end,
    is_closing = function()
      return false
    end,
    terminate = function() end,
  }
end

-- ---------------------------------------------------------------------------
-- Public API.
-- ---------------------------------------------------------------------------

function M.start()
  if client_id and vim.lsp.get_client_by_id(client_id) then
    return client_id
  end
  if not vim.lsp then
    return nil
  end
  local cfg = {
    name = "foam-aio",
    cmd = fake_process,
    root_dir = index.find_root(),
    filetypes = { "markdown" },
    flags = { debounce_text_changes = 150 },
  }
  -- vim.lsp.start_client() is deprecated in newer Neovim; prefer vim.lsp.start().
  if vim.lsp.start then
    client_id = vim.lsp.start(cfg)
  elseif vim.lsp.start_client then
    client_id = vim.lsp.start_client(cfg)
  else
    return nil
  end
  return client_id
end

function M.attach(bufnr)
  if config.get().enable_lsp == false then
    return
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "markdown" then
    return
  end
  local id = M.start()
  if id and not vim.lsp.buf_is_attached(bufnr, id) then
    vim.lsp.buf_attach_client(bufnr, id)
  end
end

function M.stop()
  if not client_id then
    return
  end
  local client = vim.lsp.get_client_by_id(client_id)
  if client then
    client.stop()
  end
  client_id = nil
end

function M.client()
  return client_id and vim.lsp.get_client_by_id(client_id) or nil
end

return M
