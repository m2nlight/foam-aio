# AGENTS.md

Guidance for AI coding assistants working in this repository.

## Overview

- Plugin name: `foam-aio.nvim`, a self-contained Neovim personal knowledge management (Foam/Markdown) plugin.
- Minimum version: Neovim 0.10+ (`vim.system`, `vim.fs`, `vim.json`).
- No external Neovim plugin dependencies. File listing, search, ranking, picking, formatting, and highlighting are implemented in local Lua by default.
- **All user commands use the `:Foam*` prefix.** Do not add `:FoamAio*` commands. `foam-aio` is only the module/tool name.

## Product requirements

- **Language**: all source code, comments, documentation, and generated text must be in English. The only permitted Chinese-language file is `README_zh.md`.
- **Markdown compatibility**: generated Markdown and preview rendering must be compatible with all Markdown content supported by GitHub, including GitHub Flavored Markdown and GitHub-rendered HTML.
- **Feature parity**: full feature parity with the VS Code Foam extension is required. Match Foam's behavior and naming where practical when adding features.
- **Performance**: prefer cached, in-memory operations. Avoid unnecessary process spawns, network calls, and repeated index rebuilds.
- **No junk or noise**: do not leave temporary files in the user's workspace; clean up any temporary files after use. Avoid noisy notifications or diagnostic messages that do not require user action.

## Layout

```text
plugin/foam-aio.lua         Entry point: require("foam-aio").setup()
lua/foam-aio/               Implementation modules (edit source here)
AGENTS.md                   This file
README.md                   User documentation (English, canonical)
README_zh.md                Chinese translation of README.md
.gitignore
```

## Key modules

| Module | Responsibility |
| --- | --- |
| `init.lua` | Exports submodules, registers `:Foam*` commands and autocmds, starts on-demand tool installs |
| `config.lua` | Default config and deep merge; add new options to `M.defaults` and README |
| `index.lua` | Note index, frontmatter, wiki-link parsing, backlinks, unresolved links |
| `template.lua` | Templates/daily notes, date placeholders, region and date/time formats |
| `preview.lua` | Markdown-to-HTML renderer and local preview server |
| `highlight.lua` | Offline Lua syntax highlighting (fenced code by language, inline code with a quick guess) |
| `html.lua` | Whitelist sanitizer for GitHub-style raw HTML (`mark`, `details`, etc.) |
| `format.lua` | Format Markdown on save with individually switchable rules |
| `linkrefs.lua` | Rebuild wiki-link reference definitions on save (Foam `linkReferenceDefinitions` modes) |
| `toc.lua` | Generate/update indented hyperlink table of contents blocks |
| `resources.lua` | Clean unused assets into `unused-assets`; track save-time removals with undo restore/exit cleanup |
| `url.lua` | Asynchronous HTTP(S) URL title extraction and Markdown link label/title updates |
| `paste.lua` | Smart paste: clipboard resources into `assets_dir`, Markdown/video/audio markup, URL title resolution |
| `edit.lua` | Markdown editing helpers (smart list newline, checkboxes, inline formatting) with plugin conflict detection |
| `lsp.lua` | In-process LSP client exposing definition, references, hover, rename, formatting, and symbols to `vim.lsp.buf.*` |
| `completion.lua` | omnifunc and nvim-cmp source: wiki links, slash commands, common syntax snippets |
| `tags.lua` | Floating Tags panel (frontmatter tags plus inline `#tag`) |
| `picker.lua` | Picker entry point: local Lua by default, optional fd/rg/fzf |
| `local_tools.lua` | Local file listing, full-text search, fuzzy ranking, native floating picker |
| `downloader.lua` | Tool/asset downloads, local sources, version tracking, update flow |
| `tools.lua` / `assets.lua` | Tool resolution and on-demand installs; preview asset cache |
| `diagnostics.lua` / `graph.lua` / `table.lua` / `slash.lua` / `util.lua` | Diagnostics, graph, table editing, slash commands, utilities |

## Conventions

- Target Lua 5.1 / LuaJIT: avoid `goto`, bitwise operators, `math.type`, and other 5.2+ features.
- Use 2-space indentation and match the surrounding style.
- Prefer local Lua implementations; external binaries are only used when `picker_backend = "tools"`, or `"auto"` with a vault above the configured threshold.
- Raw HTML must pass through the `html.lua` whitelist; never emit arbitrary HTML directly.
- Register new user commands in `init.lua` inside `register_commands()`, with names starting with `Foam`.
- Keep `README.md` and every `README_*.md` translation (currently `README_zh.md`) in sync. Any documentation change — configuration examples, command tables, keymaps, feature descriptions, or discovery rules — must be applied to all of them in the same change. `README.md` is the canonical English source.
- When adding configuration, update `config.lua`, the reading module, and the README configuration example.
- When adding a command, update the README command table.
- In Markdown tables (the README command table, LSP keymap table, etc.), escape literal `|` characters inside a cell as `\|` so the row does not split into extra columns.
- Write Git commit messages in English.
- Do not delete the `.codebuddy/` directory (project data).

## Configuration landmarks

- `format_on_save`, `format.*`: save-time formatting with per-rule switches.
- `region.*`: locale, date/time formats, timezone, week start; defaults to the system format.
- `picker_backend = "local"` (default): local implementation; `"tools"` / `"auto"` may use fd/rg/fzf.
- `tool_paths`, `tool_sources`, `asset_sources`: custom executable paths and download sources, including local files/archives for offline provisioning.
- `auto_install_tools`: downloads are only started when the picker may actually need external tools.
- `link_definitions`: save-time reference definition mode (`off`, `withExtensions`, `withoutExtensions`, `none`), an alias for Foam's `foam.edit.linkReferenceDefinitions`.
- `unused_assets_dir`, `asset_extensions`, `track_assets_on_save`: unused resource cleanup and save-time resource tracking.
- `assets_dir`, `url_title_timeout`, `url_title_user_agent`, `paste_clipboard_image`, `paste_remote_assets`: smart paste and URL title resolution.
- `markdown_editing`, `avoid_plugin_conflicts`: Markdown editing helpers and conflicting-plugin/mapping protection.
- `toc_auto_update`, `toc_min_level`, `toc_max_level`: table of contents generation and auto-update.

## Validation

There is no test framework. Use headless Neovim from the repository root for syntax and smoke checks.

Syntax check for all modules:

```bash
nvim --headless -u NONE -i NONE --cmd 'set rtp^=.' \
  -c 'lua for _,f in ipairs(vim.fn.glob("lua/foam-aio/*.lua", false, true)) do local ok,err=pcall(vim.cmd, "luafile "..f); if not ok then print("ERR "..f.." "..tostring(err)) end end' \
  -c 'qa!'
```

Render check:

```bash
nvim --headless -u NONE -i NONE --cmd 'set rtp^=.' \
  -c 'lua local p=require("foam-aio.preview"); print(p.render("==hi==\n\n```lua\nlocal x=1\n```"))' \
  -c 'qa!'
```

Command registration check:

```bash
nvim --headless -u NONE -i NONE --cmd 'set rtp^=.' \
  -c 'lua require("foam-aio").setup({auto_install_tools=false})' \
  -c 'lua local n=0; for k,_ in pairs(vim.api.nvim_get_commands({})) do if k:match("^Foam") then n=n+1 end end; print(n)' \
  -c 'qa!'
```

When testing the download/update flow, stub `fetch_latest` / `install_all` to avoid real network requests. If `.versions.json` is written into the user cache during a test, remove it afterwards.
