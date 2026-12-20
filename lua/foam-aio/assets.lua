-- Preview enhancement libraries. They are downloaded once into the foam-aio
-- cache and served from the local preview server; the CDN URL is only used as
-- a fallback when no local copy is available.

local M = {}

local util = require("foam-aio.util")
local config = require("foam-aio.config")
local downloader = require("foam-aio.downloader")

local catalog = {
  ["katex.css"] = {
    url = "https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.css",
    mime = "text/css",
  },
  ["katex.js"] = {
    url = "https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.js",
    mime = "application/javascript",
  },
  ["reveal.css"] = {
    url = "https://cdn.jsdelivr.net/npm/reveal.js@5.1.0/dist/reveal.css",
    mime = "text/css",
  },
  ["reveal-theme.css"] = {
    url = "https://cdn.jsdelivr.net/npm/reveal.js@5.1.0/dist/theme/white.css",
    mime = "text/css",
  },
  ["reveal.js"] = {
    url = "https://cdn.jsdelivr.net/npm/reveal.js@5.1.0/dist/reveal.js",
    mime = "application/javascript",
  },
  ["mermaid.js"] = {
    url = "https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.min.js",
    mime = "application/javascript",
  },
  ["chart.js"] = {
    url = "https://cdn.jsdelivr.net/npm/chart.js@4.4.3/dist/chart.umd.min.js",
    mime = "application/javascript",
  },
}

local function path(name)
  return util.join(downloader.asset_dir(), name)
end

function M.enabled()
  return config.get().preview_enhanced ~= false
end

function M.offline_enabled()
  return config.get().preview_offline_assets ~= false
end

function M.is_cached(name)
  return catalog[name] ~= nil and util.file_exists(path(name))
end

function M.source_url(name)
  local spec = catalog[name]
  if not spec then
    return nil
  end
  local override = config.get().asset_sources and config.get().asset_sources[name]
  return (override and override ~= "" and override) or spec.url
end

function M.url(name)
  if not catalog[name] then
    return nil
  end
  if M.offline_enabled() and M.is_cached(name) then
    return "/__asset/" .. name
  end
  local source = M.source_url(name)
  -- A local source cannot be referenced from the browser until it is cached.
  if downloader.local_source(source) and not M.is_cached(name) then
    return nil
  end
  return source
end

function M.mime(name)
  local spec = catalog[name]
  return spec and spec.mime or "application/octet-stream"
end

function M.content(name)
  if not M.is_cached(name) then
    return nil
  end
  local f = io.open(path(name), "rb")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  return data
end

function M.names()
  local names = {}
  for name in pairs(catalog) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

function M.status()
  local result = { dir = downloader.asset_dir(), assets = {} }
  for _, name in ipairs(M.names()) do
    result.assets[name] = { cached = M.is_cached(name), url = M.source_url(name) }
  end
  return result
end

-- Download every missing asset. With `force`, cached copies are refreshed.
-- Callback receives (downloaded, failed).
function M.ensure(callback, force)
  if not M.enabled() or not M.offline_enabled() then
    if callback then
      callback(0, 0)
    end
    return
  end
  local pending = {}
  for _, name in ipairs(M.names()) do
    if force or not M.is_cached(name) then
      pending[#pending + 1] = name
    end
  end
  if #pending == 0 then
    if callback then
      callback(0, 0)
    end
    return
  end

  util.notify("Downloading " .. #pending .. " preview assets (offline cache)", "INFO")
  local downloaded, failed = 0, 0
  local function next_one()
    if #pending == 0 then
      if callback then
        callback(downloaded, failed)
      end
      return
    end
    local name = table.remove(pending, 1)
    downloader.download(M.source_url(name), path(name), function(ok)
      if ok then
        downloaded = downloaded + 1
      else
        failed = failed + 1
      end
      next_one()
    end)
  end
  next_one()
end

function M.head_extra()
  if not M.enabled() then
    return ""
  end
  local lines = {}
  local function add(tag, name, attributes)
    local url = M.url(name)
    if url then
      if tag == "link" then
        lines[#lines + 1] = "<link " .. attributes .. '="' .. url .. '">'
      else
        lines[#lines + 1] = "<" .. tag .. " " .. attributes .. '="' .. url .. '"></' .. tag .. ">"
      end
    end
  end
  add("link", "katex.css", 'rel="stylesheet" href')
  add("link", "reveal.css", 'rel="stylesheet" href')
  add("link", "reveal-theme.css", 'rel="stylesheet" href')
  for _, name in ipairs({ "katex.js", "mermaid.js", "chart.js", "reveal.js" }) do
    local url = M.url(name)
    if url then
      lines[#lines + 1] = '<script defer src="' .. url .. '" onload="enhance && enhance()"></script>'
    end
  end
  return table.concat(lines, "\n  ")
end

return M
