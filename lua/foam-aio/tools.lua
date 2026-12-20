-- Resolves optional CLI tools from the local foam-aio cache and triggers
-- background installation when configured. All callers keep working offline
-- through the in-memory index fallback even if a download fails.

local downloader = require("foam-aio.downloader")
local config = require("foam-aio.config")
local util = require("foam-aio.util")
local assets = require("foam-aio.assets")

local M = {}

M.downloader = downloader

function M.fd()
  return downloader.resolve("fd")
end

function M.rg()
  return downloader.resolve("rg")
end

function M.fzf()
  return downloader.resolve("fzf")
end

-- Resolve a tool plus its argument style (path + kind) for callers that need
-- to build compatible flags. See downloader.resolve_tool.
function M.resolve(name)
  return downloader.resolve_tool(name)
end

function M.status()
  return downloader.status()
end

function M.install_all(callback)
  return downloader.install_all(callback)
end

function M.install(name, callback)
  return downloader.install_tool(name, callback)
end

function M.update(name, callback)
  return downloader.install_tool(name, callback, { force = true })
end

-- Check GitHub releases and refresh cached tools + preview assets.
function M.update_all(callback)
  downloader.update_all(function(results)
    assets.ensure(function(downloaded, failed)
      if callback then
        callback({ tools = results, assets = { downloaded = downloaded, failed = failed } })
      end
    end, true)
  end)
end

-- Kick off installation for tools that are missing, or prompt the user when
-- auto-install is disabled. Non-blocking and safe to call repeatedly.
function M.ensure_all(callback)
  local missing = downloader.missing_tools()
  if #missing == 0 then
    if callback then
      callback(downloader.status())
    end
    return
  end

  if downloader.suppress_missing_prompt() then
    -- The user asked not to be prompted again; keep the silent behavior.
    if config.get().auto_install_tools ~= false then
      M.install_all(callback)
    elseif callback then
      callback(downloader.status())
    end
    return
  end

  if config.get().auto_install_tools ~= false then
    util.notify("Installing optional tools: " .. table.concat(missing, ", "), "INFO")
    M.install_all(callback)
    return
  end

  M.prompt_missing(missing, callback)
end

-- Suggest how to install the missing tools manually for the current OS.
local function manual_install_hint(missing)
  local packages = {
    fd = "fd-find",
    rg = "ripgrep",
    fzf = "fzf",
  }
  local names = {}
  for _, name in ipairs(missing) do
    names[#names + 1] = packages[name] or name
  end
  return "Missing optional tools: " .. table.concat(missing, ", ")
    .. ".\nInstall them with your package manager (packages: " .. table.concat(names, ", ")
    .. "), or run :FoamInstallTools to download them."
end

-- Ask the user how to handle missing picker tools. Choices: install via the
-- command, install manually, or stop prompting (persisted).
function M.prompt_missing(missing, callback)
  vim.ui.select({
    "Install via :FoamInstallTools",
    "Install manually",
    "Don't ask again",
  }, {
    prompt = "foam-aio: optional tools missing (" .. table.concat(missing, ", ") .. ")",
  }, function(choice)
    if choice == "Install via :FoamInstallTools" then
      M.install_all(function()
        if callback then
          callback(downloader.status())
        end
      end)
    elseif choice == "Install manually" then
      util.notify(manual_install_hint(missing), "INFO")
      if callback then
        callback(downloader.status())
      end
    elseif choice == "Don't ask again" then
      downloader.set_suppress_missing_prompt(true)
      util.notify("foam-aio will not prompt about missing tools again", "INFO")
      if callback then
        callback(downloader.status())
      end
    end
  end)
end

return M
