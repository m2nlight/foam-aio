-- Downloads optional command-line tools and preview assets into Neovim's data
-- directory. Everything is cached: once a download succeeds, no network is
-- used again. Windows, Linux and macOS (x86_64 / arm64) are supported.

local uv = vim.uv or vim.loop

local util = require("foam-aio.util")
local config = require("foam-aio.config")

local M = {}

local installing = {}
local copy_file

local pinned = {
  fd = { repo = "sharkdp/fd", tag = "v10.2.0" },
  rg = { repo = "BurntSushi/ripgrep", tag = "14.1.1" },
  fzf = { repo = "junegunn/fzf", tag = "v0.56.3" },
}

local version_state = {}
local versions_loaded = false

local function strip_v(tag)
  return tostring(tag or ""):gsub("^v", "")
end

local function with_v(tag)
  return "v" .. strip_v(tag)
end

local function versions_path()
  return util.join(M.bin_dir(), ".versions.json")
end

local function load_versions()
  if versions_loaded then
    return
  end
  versions_loaded = true
  local raw = util.read_file(versions_path())
  if not raw then
    return
  end
  local ok, data = pcall(vim.json.decode, raw)
  if ok and type(data) == "table" then
    for name, tag in pairs(data) do
      if pinned[name] and type(tag) == "string" then
        version_state[name] = tag
      end
    end
  end
end

local function save_versions()
  local ok, encoded = pcall(vim.json.encode, version_state)
  if ok then
    pcall(util.write_file, versions_path(), encoded)
  end
end

function M.version(name)
  load_versions()
  return version_state[name] or (pinned[name] and pinned[name].tag) or nil
end

function M.os()
  if vim.fn.has("win32") == 1 then
    return "windows"
  elseif vim.fn.has("mac") == 1 then
    return "macos"
  end
  return "linux"
end

function M.arch()
  local machine = tostring((uv.os_uname() or {}).machine or ""):lower()
  if machine:find("arm64", 1, true) or machine:find("aarch64", 1, true) then
    return "arm64"
  elseif machine:find("x86_64", 1, true) or machine:find("amd64", 1, true) then
    return "amd64"
  end
  return machine
end

function M.cache_dir()
  return util.normalize(vim.fn.stdpath("data") .. "/foam-aio")
end

function M.bin_dir()
  local base = config.get().tools_dir or M.cache_dir()
  return util.join(base, "bin", M.os() .. "-" .. M.arch())
end

function M.asset_dir()
  return util.join(M.cache_dir(), "assets")
end

function M.tmp_dir()
  return util.join(M.cache_dir(), "tmp")
end

local function max_bytes()
  return tonumber(config.get().download_max_bytes) or (16 * 1024 * 1024)
end

local function execute(cmd, callback)
  if vim.system then
    if callback then
      vim.system(cmd, { text = false }, function(result)
        vim.schedule(function()
          callback(result.code == 0, result.stdout or "", result.stderr or "")
        end)
      end)
    else
      local result = vim.system(cmd, { text = false }):wait()
      return result.code == 0, result.stdout or "", result.stderr or ""
    end
    return true
  end

  local script = table.concat(cmd, " ")
  if callback then
    vim.fn.jobstart(script, {
      on_exit = function(_, code)
        vim.schedule(function()
          callback(code == 0, "", "")
        end)
      end,
    })
  else
    os.execute(script)
  end
  return true
end

local function download_command(url, dest)
  local limit = tostring(max_bytes())
  if vim.fn.executable("curl") == 1 then
    return {
      "curl", "-fL", "--retry", "2", "--connect-timeout", "10", "--max-time", "180",
      "--max-filesize", limit, "-o", dest, url,
    }
  end
  if vim.fn.executable("curl.exe") == 1 then
    return {
      "curl.exe", "-fL", "--retry", "2", "--connect-timeout", "10", "--max-time", "180",
      "--max-filesize", limit, "-o", dest, url,
    }
  end
  if vim.fn.executable("wget") == 1 then
    return { "wget", "-q", "-O", dest, url }
  end
  if M.os() == "windows" then
    local ps = "Invoke-WebRequest -UseBasicParsing -Uri '" .. url .. "' -OutFile '" .. dest .. "'"
    return { "powershell", "-NoProfile", "-Command", ps }
  end
  return nil
end

local function check_download(dest)
  local stat = uv.fs_stat(dest)
  if not stat or stat.size == 0 then
    return false, "empty or missing download"
  end
  if stat.size > max_bytes() then
    os.remove(dest)
    return false, "download exceeds size limit"
  end
  return true
end

-- A source may be a URL or a local file prepared by the user. Local paths are
-- copied directly, which makes fully offline provisioning possible.
function M.local_source(source)
  if not source or source == "" then
    return nil
  end
  local path = source
  if path:match("^file://") then
    path = path:gsub("^file://", "")
    if M.os() == "windows" and path:match("^/[%a]:/") then
      path = path:sub(2)
    end
  elseif path:match("^%a[%w+%.%-]*://") then
    return nil
  end
  if path:sub(1, 2) == "~/" then
    path = vim.fn.expand(path)
  end
  return util.normalize(path)
end

-- Download a URL (or copy a local source) into `dest`.
-- Calls callback(ok, error_message).
function M.download(url, dest, callback)
  vim.fn.mkdir(vim.fn.fnamemodify(util.normalize(dest), ":h"), "p")
  local source = M.local_source(url)
  if source then
    local function finish_local()
      local good, err = false, "local source not found: " .. source
      if util.file_exists(source) then
        if copy_file(source, dest) then
          good, err = check_download(dest)
        else
          err = "local copy failed: " .. source
        end
      end
      if callback then
        callback(good, err or "local copy failed")
      end
      return good, err
    end
    if callback then
      vim.schedule(finish_local)
      return true
    end
    return finish_local()
  end

  local cmd = download_command(url, dest)
  if not cmd then
    local message = "No downloader found (install curl or wget)"
    if callback then
      vim.schedule(function()
        callback(false, message)
      end)
    end
    return false, message
  end

  local function finish(ok, _, stderr)
    local good, err = false, "download failed"
    if not ok then
      err = util.trim(stderr) ~= "" and util.trim(stderr) or "download failed"
    else
      good, err = check_download(dest)
    end
    if callback then
      callback(good, err)
    end
    return good, err
  end

  if callback then
    execute(cmd, finish)
    return true
  end
  return finish(execute(cmd))
end

local function extract_command(archive, dir)
  local lower = archive:lower()
  if lower:match("%.zip$") then
    if M.os() == "windows" and vim.fn.executable("powershell") == 1 then
      local ps = "Expand-Archive -Path '" .. archive .. "' -DestinationPath '" .. dir .. "' -Force"
      return { "powershell", "-NoProfile", "-Command", ps }
    elseif vim.fn.executable("unzip") == 1 then
      return { "unzip", "-o", archive, "-d", dir }
    end
    return { "tar", "-xf", archive, "-C", dir }
  end
  if lower:match("%.tar%.gz$") or lower:match("%.tgz$") then
    return { "tar", "-xzf", archive, "-C", dir }
  end
  return { "tar", "-xf", archive, "-C", dir }
end

function M.extract(archive, dir, callback)
  vim.fn.mkdir(util.normalize(dir), "p")
  return execute(extract_command(archive, dir), callback)
end

local function find_file(dir, name)
  local handle = uv.fs_scandir(dir)
  if not handle then
    return nil
  end
  while true do
    local entry = uv.fs_scandir_next(handle)
    if not entry then
      return nil
    end
    local path = util.join(dir, entry)
    local stat = uv.fs_stat(path)
    if stat and stat.type == "directory" then
      local found = find_file(path, name)
      if found then
        return found
      end
    elseif entry == name then
      return path
    end
  end
end

copy_file = function(src, dest)
  if uv.fs_copyfile then
    local ok = uv.fs_copyfile(src, dest)
    if ok then
      return true
    end
  end
  local input = io.open(src, "rb")
  if not input then
    return false
  end
  local output = io.open(dest, "wb")
  if not output then
    input:close()
    return false
  end
  output:write(input:read("*a"))
  input:close()
  output:close()
  return true
end

local function tool_specs()
  local os_name, arch = M.os(), M.arch()
  local fd_target, rg_target, fzf_os, fzf_arch
  if os_name == "windows" then
    fd_target, rg_target, fzf_os, fzf_arch = "x86_64-pc-windows-msvc", "x86_64-pc-windows-msvc", "windows", "amd64"
  elseif os_name == "macos" then
    fd_target = arch == "arm64" and "aarch64-apple-darwin" or "x86_64-apple-darwin"
    rg_target = fd_target
    fzf_os = "darwin"
    fzf_arch = arch == "arm64" and "arm64" or "amd64"
  else
    fd_target = arch == "arm64" and "aarch64-unknown-linux-gnu" or "x86_64-unknown-linux-musl"
    rg_target = fd_target
    fzf_os = "linux"
    fzf_arch = arch == "arm64" and "arm64" or "amd64"
  end

  local ext = os_name == "windows" and "zip" or "tar.gz"
  local exe = os_name == "windows" and ".exe" or ""
  load_versions()
  local fd_tag = with_v(M.version("fd"))
  local rg_tag = strip_v(M.version("rg"))
  local fzf_tag = strip_v(M.version("fzf"))
  local function source_for(name, default)
    local override = config.get().tool_sources and config.get().tool_sources[name]
    return (override and override ~= "" and override) or default
  end
  return {
    fd = {
      url = source_for("fd", "https://github.com/sharkdp/fd/releases/download/" .. fd_tag .. "/fd-" .. fd_tag .. "-"
        .. fd_target .. "." .. ext),
      binary = "fd" .. exe,
    },
    rg = {
      url = source_for("rg", "https://github.com/BurntSushi/ripgrep/releases/download/" .. rg_tag .. "/ripgrep-"
        .. rg_tag .. "-" .. rg_target .. "." .. ext),
      binary = "rg" .. exe,
    },
    fzf = {
      url = source_for("fzf", "https://github.com/junegunn/fzf/releases/download/" .. with_v(fzf_tag) .. "/fzf-"
        .. fzf_tag .. "-" .. fzf_os .. "_" .. fzf_arch .. "." .. ext),
      binary = "fzf" .. exe,
    },
  }
end

function M.tool_url(name)
  local spec = tool_specs()[name]
  return spec and spec.url or nil
end

-- System commands that can replace a downloaded tool, in preference order.
-- `kind` tells callers which argument style the command expects, so they can
-- build version-compatible flags (e.g. `grep` for `rg`, `find` for `fd`).
local system_commands = {
  fd = {
    { name = "fd", kind = "fd" },
    { name = "fdfind", kind = "fd" },
    { name = "find", kind = "find" },
  },
  rg = {
    { name = "rg", kind = "rg" },
    { name = "grep", kind = "grep" },
  },
  fzf = {
    { name = "fzf", kind = "fzf" },
  },
}

-- Windows ships a `find.exe` that searches file contents instead of listing
-- files, so it cannot stand in for `fd`. mingw/Git Bash ship a real GNU find,
-- which is detected via `--version` (Windows `find.exe` has no `--version`).
local find_variant_cache = nil

local function is_unix_find(name)
  if find_variant_cache ~= nil then
    return find_variant_cache
  end
  local ok, out = pcall(vim.fn.systemlist, { name, "--version" })
  local text = ok and table.concat(out or {}, "\n"):lower() or ""
  find_variant_cache = text:find("gnu") ~= nil
  return find_variant_cache
end

local function candidate_usable(name, kind)
  if vim.fn.executable(name) ~= 1 then
    return false
  end
  if kind == "find" and M.os() == "windows" and not is_unix_find(name) then
    return false
  end
  return true
end

-- Resolve a tool to its command path plus an argument "kind". A configured
-- tool path or a locally cached binary wins; otherwise the first usable system
-- command is returned, so nothing is downloaded when the system already
-- provides an equivalent.
function M.resolve_tool(name)
  local configured = config.get().tool_paths and config.get().tool_paths[name]
  if configured and configured ~= "" then
    local path = configured:sub(1, 2) == "~/" and vim.fn.expand(configured) or configured
    path = util.normalize(path)
    if uv.fs_stat(path) then
      return { path = path, kind = name }
    end
  end

  local binary = M.os() == "windows" and (name .. ".exe") or name
  local local_path = util.join(M.bin_dir(), binary)
  if uv.fs_stat(local_path) then
    return { path = local_path, kind = name }
  end

  for _, candidate in ipairs(system_commands[name] or {}) do
    if candidate_usable(candidate.name, candidate.kind) then
      return { path = candidate.name, kind = candidate.kind }
    end
  end
  return nil
end

function M.resolve(name)
  local resolved = M.resolve_tool(name)
  return resolved and resolved.path or nil
end

-- Return the picker tools that have no system command, cached binary, or
-- configured path available (not even a grep/find fallback).
function M.missing_tools()
  local missing = {}
  for _, name in ipairs({ "fd", "rg", "fzf" }) do
    if not M.resolve(name) then
      missing[#missing + 1] = name
    end
  end
  return missing
end

-- Persistent "don't ask again" flag for the missing-tools prompt.
local prompt_state_path = nil
local prompt_state = nil

local function prompt_state_file()
  if not prompt_state_path then
    prompt_state_path = util.join(M.cache_dir(), "prompt.json")
  end
  return prompt_state_path
end

local function load_prompt_state()
  if prompt_state ~= nil then
    return prompt_state
  end
  prompt_state = {}
  local raw = util.read_file(prompt_state_file())
  if raw then
    local ok, data = pcall(vim.json.decode, raw)
    if ok and type(data) == "table" then
      prompt_state = data
    end
  end
  return prompt_state
end

local function save_prompt_state()
  pcall(util.write_file, prompt_state_file(), vim.json.encode(prompt_state or {}))
end

function M.suppress_missing_prompt()
  return load_prompt_state().suppress_missing_tools == true
end

function M.set_suppress_missing_prompt(value)
  local state = load_prompt_state()
  state.suppress_missing_tools = value
  save_prompt_state()
end

-- Install one tool. Pass `opts.force = true` to replace an existing copy.
function M.install_tool(name, callback, opts)
  opts = opts or {}
  local spec = tool_specs()[name]
  if not spec then
    if callback then
      callback(false, "unknown tool: " .. name)
    end
    return false
  end
  if not opts.force and M.resolve(name) then
    if callback then
      callback(true, M.resolve(name))
    end
    return true
  end
  if installing[name] then
    table.insert(installing[name], callback or function() end)
    return true
  end

  installing[name] = { callback or function() end }
  local tmp = util.join(M.tmp_dir(), name)
  local archive = util.join(tmp, name .. (spec.url:match("%.zip$") and ".zip" or ".tar.gz"))
  local extracted = util.join(tmp, "extracted")
  vim.fn.delete(extracted, "rf")
  vim.fn.mkdir(extracted, "p")
  os.remove(archive)

  local function done(ok, path, err)
    local callbacks = installing[name]
    installing[name] = nil
    for _, cb in ipairs(callbacks or {}) do
      cb(ok, path or err)
    end
  end

  -- A user-supplied local source may be the executable itself, not an archive.
  local binary_source = M.local_source(spec.url)
  if binary_source
    and vim.fn.fnamemodify(binary_source, ":t"):lower() == spec.binary:lower()
    and util.file_exists(binary_source) then
    vim.fn.mkdir(M.bin_dir(), "p")
    local target = util.join(M.bin_dir(), spec.binary)
    local copied = copy_file(binary_source, target)
    if copied and M.os() ~= "windows" and uv.fs_chmod then
      uv.fs_chmod(target, 493)
    end
    if copied then
      version_state[name] = M.version(name)
      save_versions()
      util.notify("Installed " .. name .. " from " .. binary_source, "INFO")
    end
    done(copied, copied and target or nil, copied and nil or ("could not install " .. name))
    return true
  end

  M.download(spec.url, archive, function(ok, err)
    if not ok then
      done(false, nil, err)
      return
    end
    M.extract(archive, extracted, function(extracted_ok)
      local source = extracted_ok and find_file(extracted, spec.binary) or nil
      local target = util.join(M.bin_dir(), spec.binary)
      local copied = source and copy_file(source, target) or false
      if copied and M.os() ~= "windows" and uv.fs_chmod then
        uv.fs_chmod(target, 493) -- 0755
      end
      os.remove(archive)
      if copied then
        version_state[name] = M.version(name)
        save_versions()
        util.notify("Installed " .. name .. " " .. M.version(name) .. " to " .. M.bin_dir(), "INFO")
      end
      done(copied, copied and target or nil, copied and nil or ("could not install " .. name))
    end)
  end)
  return true
end

function M.install_all(callback, opts)
  local names = { "fd", "rg", "fzf" }
  local results = {}
  local function next_one()
    if #names == 0 then
      if callback then
        callback(results)
      end
      return
    end
    local name = table.remove(names, 1)
    M.install_tool(name, function(ok, path)
      results[name] = { ok = ok, path = path, version = M.version(name) }
      next_one()
    end, opts)
  end
  next_one()
end

-- Query GitHub for the newest release tag. Falls back to the pinned version
-- when offline or rate-limited, so the update command never hard-fails.
function M.fetch_latest(name, callback)
  local spec = pinned[name]
  if not spec then
    if callback then
      callback(nil)
    end
    return
  end
  local dest = util.join(M.tmp_dir(), "release-" .. name .. ".json")
  local url = "https://api.github.com/repos/" .. spec.repo .. "/releases/latest"
  M.download(url, dest, function(ok)
    local tag = nil
    if ok then
      local raw = util.read_file(dest)
      if raw then
        local decoded, data = pcall(vim.json.decode, raw)
        if decoded and type(data) == "table" and type(data.tag_name) == "string" then
          tag = data.tag_name
        end
      end
    end
    os.remove(dest)
    if callback then
      callback(tag)
    end
  end)
end

-- Refresh release tags and force re-download every tool into the cache.
function M.update_all(callback)
  local names = { "fd", "rg", "fzf" }
  load_versions()
  util.notify("Checking latest tool releases…", "INFO")
  local function next_version()
    if #names == 0 then
      save_versions()
      M.install_all(callback, { force = true })
      return
    end
    local name = table.remove(names, 1)
    M.fetch_latest(name, function(tag)
      if tag then
        version_state[name] = tag
      else
        version_state[name] = M.version(name)
      end
      next_version()
    end)
  end
  next_version()
end

function M.status()
  load_versions()
  local result = {
    dir = M.bin_dir(),
    cache = M.cache_dir(),
    tools = {},
    kinds = {},
    versions = {},
    sources = {},
    configured = config.get().tool_paths or {},
  }
  for _, name in ipairs({ "fd", "rg", "fzf" }) do
    local resolved = M.resolve_tool(name)
    result.tools[name] = resolved and resolved.path or nil
    result.kinds[name] = resolved and resolved.kind or nil
    result.versions[name] = M.version(name)
    result.sources[name] = M.tool_url(name)
  end
  return result
end

return M
