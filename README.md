# foam-aio.nvim

`foam-aio.nvim` is an all-in-one personal-knowledge-management plugin for Neovim. It reuses the Markdown files, `.foam/templates` directory, reference-style link definitions, and `$FOAM_*` template variables of an existing Foam workspace, while moving the daily editing workflow into Neovim. No external Neovim plugin is required.

Current version: `0.1.0`. Run `:FoamVersion` to see the version and description of the installed copy, or read them from Lua via `require("foam-aio").version` / `require("foam-aio").description`.

It is not a reimplementation of the whole VS Code Foam extension. It focuses on the subset needed for everyday note taking: wiki links, backlinks, tags, templates, daily notes, search, link maintenance, LSP-style diagnostics, a simple graph view, an offline-capable live preview, and locally cached CLI tools.

## Features

- Wiki links: `[[Note]]`, `[[Note|Alias]]`, `[[Note#Heading]]`, and `[[Note^block-id]]`
- Reference-style link definitions such as `[Title]: <notes/2026/08/Note.md> "Title"`
- URI-encoded paths, including spaces, `+`, and percent-encoded UTF-8 characters
- Backlinks shown in the quickfix list
- Frontmatter tags and tag-based note listing
- Full-text search over note titles and contents
- Template creation from `.foam/templates/*.md`
- Daily notes from a template with `foam_template.filepath`
- Placeholder substitution for `$FOAM_TITLE`, `$FOAM_DATE_*`, `${CURRENT_*}`, and `$CURRENT_*`
- `[[` and slash-command completion through Neovim's built-in omnifunc, automatic nvim-cmp registration, and a blink.cmp source
- `/today` and `/day` slash commands with completion to open today's daily note
- Insert a wiki link and append its reference definition automatically
- Insert GitHub-clickable `[Title](relative/path.md)` links for notes pushed to GitHub
- Create a note from the `new-note` template with `title`/`date`/`tags` frontmatter when following an unresolved `[[wiki link]]`
- Locate wiki link targets with `fd`/`rg` candidates and `fzf` ranking/selection
- Link diagnostics for unresolved links and missing definition targets via `vim.diagnostic`
- Rename a note and update wiki links and reference definitions across the workspace
- Generate a static HTML graph of note links
- Live Markdown preview in the browser with automatic refresh on edit
- Preview extensions: KaTeX math, Mermaid diagrams, Chart.js charts, reveal.js slides
- Built-in preview themes plus an in-browser panel to view/edit CSS and switch styles
- Fenced code with line numbers, highlighted lines, and a configurable run marker
- Audio, video, images, task lists, and `<!-- include: path -->` file inclusion in the preview
- Markdown extensions: emoji shortcodes, super/subscript, `==highlight==`, `<mark>`, footnotes, abbreviations, alerts, and definition lists
- GitHub-style raw HTML in the preview: `<details>/<summary>`, `<kbd>`, tables, links, and other whitelisted tags
- Offline syntax highlighting for fenced code (language aware) and quick-guess highlighting for inline `` `code` ``
- Completion for common syntax: `==`, `<mark>`, `<details>`, fenced code, tables, tasks, math, footnotes, and more
- Floating **Tags panel** with filtering, note counts, and quick jumps (frontmatter tags plus inline `#tags`)
- Local Lua implementations of file listing, full-text search, fuzzy ranking, and the picker; optional cached `fd`/`rg`/`fzf` for large vaults (Windows, Linux, macOS)
- Downloadable preview assets (KaTeX, Mermaid, Chart.js, reveal.js) served locally after the first download
- `:FoamUpdateTools` to check GitHub releases and refresh cached tools/assets
- Optional Markdown formatting on save with individually switchable rules; `:FoamFormat` formats on demand
- Clean unused image/video/attachment resources into `unused-assets` (duplicates get a numeric suffix)
- Save-time resource tracking: removed resources move to `unused-assets`, come back on undo, and are finalized when leaving Neovim or the working directory
- Resolve HTTP(S) URL titles asynchronously (`:FoamResolveUrl`): update existing link labels, reference definition titles, autolinks, and bare URLs in Markdown buffers
- Smart paste (`:FoamPaste`): store local image/video/audio/attachment files and clipboard screenshots in `assets_dir`, generating Markdown image or HTML `<video>`/`<audio>` markup; pasted URLs fetch page titles asynchronously and direct remote media URLs can be cached locally
- Markdown editing helpers: smart list/task/blockquote continuation on Enter, task checkbox toggling, and inline bold/italic/code/strikethrough/highlight toggles
- Conflict-safe keymaps: existing insert mappings and known Markdown plugins (`img-clip.nvim`, `markdown-paste-image.nvim`, `mkdnflow.nvim`, `bullets.vim`, `autolist.vim`, `vim-markdown`, ...) are detected so foam-aio does not override their editing behavior
- Generate an indented, hyperlinked table of contents at the cursor and keep it updated when headings change
- Update `foam.edit.linkReferenceDefinitions`-style reference definitions on save, always as the last block of the file
- Markdown table editing: insert/delete rows and columns, set column alignment
- No Neovim plugin dependency; Neovim 0.10+ is enough

## Inspiration

Foam showed that a local folder of plain Markdown files can be a durable personal knowledge base. Obsidian popularized the everyday workflow of backlinks, daily notes, tags, and graph views. Neovim's Lua plugin API makes it possible to reproduce the useful parts of that workflow without leaving the editor.

`foam-aio.nvim` is also inspired by `obsidian.nvim`, `telekasten.nvim`, and `markdown-oxide`. Compared with those projects, it deliberately stays self-contained: it reads the existing `.foam` layout and reference-style definitions used by this workspace instead of asking for a new vault format.

Like Foam, this plugin treats plain Markdown files as a durable material: they hold their shape while remaining easy to reshape.

## Installation

Initialize the plugin by calling `require("foam-aio").setup()`. It registers all `:Foam*` commands and autocmds, and starts the in-process LSP client on Markdown buffers.

The plugin loads its heavier submodules lazily — the preview renderer, syntax highlighter, tools/downloader, picker, tags panel, and table editor are each `require`d only when their feature is first used — so `setup()` itself stays fast.

With `lazy.nvim` (or LazyVim's `lua/plugins/`):

```lua
{
  -- "main" is required: the repository is cloned as "foam-aio" but the Lua
  -- module is "foam-aio", so lazy.nvim would otherwise require("foam-aio").
  "m2nlight/foam-aio",
  main = "foam-aio",
  -- Lazy-load it for maximum startup speed (pick one trigger):
  event = "VeryLazy",          -- load after Neovim is fully loaded (recommended)
  -- ft = "markdown",          -- load only when a Markdown buffer opens
  -- cmd = "FoamDailyNote",    -- load on the first :Foam* command
  opts = {
    -- Optional. By default Foam discovers the root by walking upward from the
    -- current buffer and looking for .foam, README.md + notes, or .git + notes.
    -- Empty folders and folders with only a README.md are also valid roots.
    root = "/path_to_notebook/",
  },
}
```

Passing `opts` makes lazy.nvim call `require("foam-aio").setup(opts)` for you; omit it to use the defaults. With a local checkout:

```lua
{
  dir = "/path/to/foam-aio.nvim",
  main = "foam-aio",
  opts = {},
}
```

Without a plugin manager:

```lua
vim.opt.rtp:append("/path/to/foam-aio.nvim")
require("foam-aio").setup()
```

`setup()` is idempotent: it re-applies configuration-dependent autocmds each time, so calling it again with different options (for example after a `lazy.nvim` config change) correctly updates `diagnostics`, `keymaps`, `format_on_save`, `open_daily_note_on_startup`, and `enable_lsp`.

Run `:FoamInit [dir]` to scaffold a new workspace: it writes `.foam/foam-aio.json`, a starter `README.md` with a notes index and journal, `daily-note.md` and `new-note.md` in `.foam/templates`, and a `.gitignore` that excludes `unused-images/` and `unused-assets/`. Existing `README.md`, `.gitignore` and template files are left untouched.

### LazyVim

With LazyVim, drop the spec into `~/.config/nvim/lua/plugins/foam-aio.lua` (on Windows `%LOCALAPPDATA%\nvim\lua\plugins\foam-aio.lua`):

```lua
return {
  "m2nlight/foam-aio",
  main = "foam-aio",
  event = "VeryLazy",
  opts = {
    -- root = vim.fn.expand("~/Notes"), -- optional; auto-discovered by default
  },
  -- Optional example keymaps. Foam already binds `gx` in Markdown buffers,
  -- and LazyVim's default `gd`/`gr`/`K`/`<leader>cr` work through the
  -- in-process LSP client (see LSP integration below).
  keys = {
    { "<leader>ff", "<cmd>FoamFind<CR>",      desc = "Foam: find note" },
    { "<leader>fb", "<cmd>FoamBacklinks<CR>", desc = "Foam: backlinks" },
    { "<leader>fn", "<cmd>FoamNewNote<CR>",   desc = "Foam: new note" },
    { "<leader>fd", "<cmd>FoamDailyNote<CR>", desc = "Foam: daily note" },
  },
}
```

LazyVim maps `<leader>cf` to `conform.nvim`, which runs formatters as separate processes and cannot call Foam's in-process Lua formatter. To keep that keybinding while using Foam for Markdown, remap it on Markdown buffers as shown in the [LSP integration](#lsp-integration) section, or just use `:FoamFormat` / `gq`. Foam registers its completion source with nvim-cmp automatically; see [Completion plugin integration](#completion-plugin-integration) for details and blink.cmp setup.

## Configuration

All options are optional:

```lua
require("foam-aio").setup({
  root = nil,
  templates_dir = ".foam/templates",
  region = {}, -- date/time locale and formats; defaults to the system locale
  notes_extensions = { "md", "markdown" },
  exclude_dirs = {
    ".git",
    ".foam/templates",
    "foam.nvim",
    "foam-aio.nvim",
    "node_modules",
    "vendor",
  },
  link_definitions = "withExtensions", -- "off", "withExtensions", "withoutExtensions", or "none"
  add_definition_on_insert = true,
  unused_assets_dir = "unused-assets",
  assets_dir = "assets", -- resources pasted via :FoamPaste
  url_title_timeout = 15, -- seconds per URL title request
  url_title_user_agent = "Mozilla/5.0 (compatible; foam-aio.nvim)",
  paste_clipboard_image = true, -- save clipboard images into assets_dir
  paste_remote_assets = true, -- download direct remote image/video/audio URLs into assets_dir
  markdown_editing = true, -- smart list newline and formatting/checkbox commands
  avoid_plugin_conflicts = true, -- skip automatic keymaps when conflicting plugins/mappings exist
  asset_extensions = {
    "png", "jpg", "jpeg", "gif", "svg", "webp", "bmp", "ico", "tif", "tiff",
    "avif", "heic", "mp4", "webm", "mov", "avi", "mkv", "m4v", "mp3", "wav",
    "m4a", "ogg", "flac", "aac", "pdf", "doc", "docx", "xls", "xlsx", "ppt",
    "pptx", "pptm", "rtf", "txt", "csv", "pages", "numbers", "key", "zip", "tar",
    "gz", "7z", "rar", "psd", "ai", "eps", "drawio", "excalidraw",
  },
  track_assets_on_save = true,
  toc_auto_update = true,
  toc_min_level = 1,
  toc_max_level = 6,
  create_missing_note = true, -- create unresolved links from the new-note template
  open_daily_note_on_startup = false,
  link_style = "wiki", -- "wiki" or "github"
  link_picker = "unresolved", -- "unresolved", "always", or "off"
  graph_file = ".foam/graph.html",
  keymaps = true,
  diagnostics = true,
  enable_lsp = true, -- attach the in-process LSP client to Markdown buffers
  format_on_save = true, -- format Markdown before saving
  format = {
    trim_trailing_whitespace = true,
    preserve_hard_breaks = true,
    ensure_final_newline = true,
    normalize_headings = true,
    max_blank_lines = 2,
    normalize_table_pipes = false,
  },
  preview_host = "127.0.0.1",
  preview_port = 0, -- 0 = pick a free port automatically
  preview_refresh_ms = 400,
  preview_enhanced = true, -- load KaTeX/Mermaid/Chart.js/reveal.js from CDN
  preview_code_line_numbers = true,
  preview_code_run_marker = "run",
  preview_include_max_depth = 4,
  preview_theme = "auto", -- auto, github, github-dark, academic, minimal, newspaper
  preview_custom_css = "", -- initial custom CSS
  preview_style_file = ".foam/preview.css", -- saved by the preview panel
  preview_code_highlight = true, -- offline syntax highlighting for fenced code
  preview_inline_code_highlight = "guess", -- "guess" or "none"
  preview_offline_assets = true, -- cache preview libraries for offline use
  picker_backend = "local", -- "local", "tools", or "auto"
  picker_external_threshold = 2000, -- "auto" switches tools above this note count
  auto_install_tools = true, -- false prompts instead of downloading
  tools_dir = nil, -- defaults to stdpath("data")/foam-aio
  tool_paths = {}, -- explicit executables, e.g. { fd = "/opt/bin/fd" }
  tool_sources = {}, -- per-tool URL or local archive path (mirror/offline setup)
  asset_sources = {}, -- per-asset URL or local file path
  download_max_bytes = 16 * 1024 * 1024, -- skip unusually large downloads
  tags_panel = { width = 52, height = 18 },
})
```

`link_definitions` corresponds to Foam's `foam.edit.linkReferenceDefinitions` setting: `"withExtensions"` keeps the file extension in generated reference definitions, `"withoutExtensions"` omits it, `"none"` removes definitions generated for wiki links, and `"off"` disables automatic management (the default is `"withExtensions"`). Foam-style aliases such as `edit = { link_reference_definitions = ... }` or `foam = { edit = { linkReferenceDefinitions = ... } }` are also accepted.

Set `keymaps = false` if you prefer to define your own mappings.

Set `diagnostics = false` to disable the automatic `vim.diagnostic` reporting of unresolved links and missing definition targets.

## Commands

All user commands use the `:Foam*` prefix; the tool itself is named `foam-aio`.

| Command | Description |
| --- | --- |
| `:FoamFollowLink` | Follow the wiki link under the cursor. |
| `:FoamOpenLink [edit\|split\|vsplit\|tabedit]` | Alias of `:FoamFollowLink`. |
| `:FoamInsertLink [wiki\|github]` | Pick a note and insert a wiki link (with reference definition) or a GitHub-clickable link. |
| `:FoamInsertGithubLink` | Shortcut for `:FoamInsertLink github`. |
| `:FoamResolveUrl [all]` | Resolve HTTP(S) URL titles asynchronously and update Markdown link labels (aliases: `:FoamUrlTitle`). Without `all`, resolves the cursor line or placeholder links in the buffer; `all` updates every URL link. |
| `:FoamPaste [text\|url\|path]` | Smart paste from the clipboard: saves resources into `assets_dir` and inserts Markdown/video/audio markup; resolves pasted URL titles asynchronously. An explicit argument bypasses the clipboard. |
| `:FoamToggleCheckbox` | Toggle Markdown task list checkboxes on the cursor line or visual range. |
| `:FoamToggleBold` / `:FoamToggleItalic` / `:FoamToggleCode` / `:FoamToggleStrike` / `:FoamToggleHighlight` | Toggle inline Markdown formatting around the word under the cursor or the visual selection. |
| `:FoamBacklinks` | Show backlinks for the current note in the quickfix list. |
| `:FoamTags [tag]` | Pick a tag or show notes for the given tag. |
| `:FoamSearch [query]` | Search note titles and contents. |
| `:FoamNewNote [title]` | Create a note from a template. |
| `:FoamDailyNote [date]` | Create or open a daily note. Accepts `today`, `yesterday`, `tomorrow`, `+1`, `-1`, or `YYYY-MM-DD`. |
| `:FoamSlash /today\|/day` | Run a slash command directly. |
| `:FoamCheckLinks` | List unresolved wiki links and missing definition targets. |
| `:FoamFind [query]` | Find and open a note using fd/rg candidates and fzf selection. |
| `:FoamRename [new-name]` | Rename the current note and update links across the workspace. |
| `:FoamGraph` | Write `.foam/graph.html` and open it with the system viewer. |
| `:FoamPreview` | Start the browser live preview for the current buffer. |
| `:FoamPreviewStop` | Stop the browser live preview. |
| `:FoamRefresh` | Clear and rebuild the in-memory index on next use. |
| `:FoamTableInsertColumn` | Insert an empty column after the column under the cursor. |
| `:FoamTableDeleteColumn` | Delete the column under the cursor. |
| `:FoamTableInsertRow` | Insert an empty row after the row under the cursor. |
| `:FoamTableDeleteRow` | Delete the row under the cursor. |
| `:FoamTableSetAlignment [left\|center\|right\|none] [all]` | Set the alignment of the current column, or of every column with `all`. Prompts when omitted. |
| `:FoamTagsPanel [filter]` | Open the floating Tags panel (`CR` notes, `o` open, `f` filter, `r` refresh, `q` close). |
| `:FoamInstallTools [fd\|rg\|fzf]` | Download missing tools into the local cache (all when omitted). |
| `:FoamToolsStatus` | Show resolved tool paths, cached versions, and the cache directory. |
| `:FoamDownloadAssets` | Cache KaTeX/Mermaid/Chart.js/reveal.js for offline previews. |
| `:FoamUpdateTools [all\|tools\|assets]` | Check GitHub releases and force-refresh cached tools and/or assets. |
| `:FoamFormat` | Format the current Markdown buffer immediately. |
| `:FoamFormatToggle [on\|off]` | Toggle format-on-save, or set it explicitly. |
| `:FoamCleanUnusedAssets` | Move unreferenced image/video/attachment files into `unused-assets` (aliases: `:FoamCleanupUnusedAssets`, `:FoamCleanUpUnusedAssets`). |
| `:FoamTOC` | Generate a table of contents at the cursor or update the TOC under the cursor (aliases: `:FoamGenerateTOC`, `:FoamUpdateTOC`). |
| `:FoamVersion` | Show the plugin version and description. |
| `:FoamInit [dir]` | Initialize a Foam workspace in `dir` (default: current directory): generate `.foam/foam-aio.json`, a starter `README.md`, `daily-note.md` and `new-note.md` templates in `.foam/templates`, and a `.gitignore` ignoring `unused-images/` and `unused-assets/`. Existing `README.md`, `.gitignore` and templates are kept. |


## Keymaps and completion

When `keymaps = true`, Foam sets `gx` in Markdown buffers only if `gx` is not already mapped. It also sets the buffer `omnifunc`, and installs a buffer-local insert-mode `<CR>` mapping for smart Markdown list continuation unless `<CR>` is already mapped or a conflicting Markdown plugin is detected (see below).

Type `[[` and press `<C-x><C-o>` to complete note titles and link-definition labels. Typing `/` opens the slash-command popup automatically while you type, including inside Markdown table cells; `<C-x><C-o>` still works on demand. When nvim-cmp or the registered blink.cmp source is active, those plugins render the candidates instead of the built-in popup. Common syntax triggers are also completable: `==`, `<m`, `<d`, `` ``` ``, `` ```m ``, `|`, `- [`, `>`, `$$`, `[^`, `#`, and `<!--`. For example, type `==` and press `<C-x><C-o>` to insert `==highlight==`, or `<d` for a `<details>/<summary>` block.

You can also map commands yourself:

```lua
vim.keymap.set("n", "<leader>lf", "<cmd>FoamFollowLink<CR>")
vim.keymap.set("n", "<leader>lb", "<cmd>FoamBacklinks<CR>")
vim.keymap.set("n", "<leader>ld", "<cmd>FoamDailyNote<CR>")
vim.keymap.set("n", "<leader>mp", "<cmd>FoamPaste<CR>")
vim.keymap.set("n", "<leader>mu", "<cmd>FoamResolveUrl<CR>")
vim.keymap.set("x", "<leader>mb", ":FoamToggleBold<CR>")
```

### Completion plugin integration

Foam registers an LSP-shaped `foam` source with `nvim-cmp` automatically when nvim-cmp is available, adding it to the configured sources without replacing your existing ones. Registration is retried whenever a Markdown buffer is opened, so it also works when the completion plugin initializes after Foam. It provides `[[` note links, slash commands, and common syntax snippets through the cmp UI. Foam only yields its built-in slash popup after `foam` is confirmed in cmp's effective source list; otherwise the built-in popup remains available. Manual registration is also possible through `require("foam-aio.completion").cmp_source()`.

For `blink.cmp`, register the included source module:

```lua
require("blink.cmp").setup({
  sources = {
    default = { "lsp", "buffer", "snippets", "path", "foam" },
    providers = {
      foam = { name = "Foam", module = "foam-aio.blink" },
    },
  },
})
```

Add `foam` to `sources.per_filetype.markdown` instead if you want it only in Markdown buffers, with `inherit_defaults = true` to keep your default sources.

## LSP integration

With `enable_lsp = true` (the default), Foam attaches a lightweight, in-process LSP client to Markdown buffers so the standard `vim.lsp.buf.*` commands — and every editor keybinding that calls them, including LazyVim's defaults — work on notes without a real language server:

| Standard LSP command | LazyVim key | Foam behavior |
| --- | --- | --- |
| `vim.lsp.buf.definition` | `gd` | Follow the `[[wiki link]]` under the cursor (or a reference definition on the line) to its target note; an unresolved link creates the note from the `new-note` template when `create_missing_note = true`. |
| `vim.lsp.buf.declaration` | `gD` | Same as definition. |
| `vim.lsp.buf.type_definition` | `gT` | Same as definition. |
| `vim.lsp.buf.implementation` | `gI` | Same as definition. |
| `vim.lsp.buf.references` | `gr` | Show backlinks for the note or link target in the quickfix list. |
| `vim.lsp.buf.hover` | `K` | Show the resolved title, relative path, and tags. |
| `vim.lsp.buf.rename` | `<leader>cr` / `F2` | Rename the note and update wiki links and reference definitions across the workspace. |
| `vim.lsp.buf.format` | `<leader>cf` (see below) | Format the buffer with the built-in Markdown formatter. |
| `vim.lsp.buf.document_symbol` | `<leader>cO` | List Markdown headings as document symbols. |
| `vim.lsp.buf.workspace_symbol` | `<leader>cs` | List note titles across the workspace. |

The client is fully in-process (no external server or process), answers requests by reading the in-memory index and the current buffer, and negotiates `positionEncoding = "utf-8"` so link resolution is byte-accurate even around CJK text. If you run a dedicated Markdown language server (for example `marksman`), both clients can coexist; results are merged, or set `enable_lsp = false` to keep only yours.

LazyVim's `<leader>cf` is bound to `conform.nvim`, which runs formatters as separate processes and therefore cannot call Foam's in-process Lua formatter directly. To keep that keybinding while using Foam for Markdown, remap it to the LSP formatting route on Markdown buffers:

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "markdown",
  callback = function(args)
    vim.keymap.set("n", "<leader>cf", function()
      vim.lsp.buf.format({ bufnr = args.buf })
    end, { buffer = args.buf, desc = "Format Markdown with Foam" })
  end,
})
```

Alternatively use `gq`/`gqq` mapped to `vim.lsp.buf.format()`, or run `:FoamFormat` directly.

## Slash commands and links

Foam's date snippets are supported. Type `/` in a Markdown buffer and press `<C-x><C-o>` to complete them; a command also runs automatically once you type it on a line by itself. nvim-cmp users get the same candidates from the `foam` source. `:FoamSlash /tomorrow` runs one without typing in the buffer.

| Snippet | Target date |
| --- | --- |
| `/day`, `/today` | today |
| `/tomorrow`, `/yesterday` | tomorrow / yesterday |
| `/monday` … `/sunday` | next occurrence of that weekday |
| `/+Nd`, `/-Nd` | N days after / before today |
| `/+Nw`, `/-Nw` | N weeks after / before today |
| `/+Nm`, `/-Nm` | N months after / before today |
| `/+Ny`, `/-Ny` | N years after / before today |

`N` defaults to 1, so `/+1d` and `/-1m` work as in Foam. Typing `/+3` suggests all four `/+3*` variants; `/+3w` completes directly. Candidates appear automatically as soon as `/` is typed. Each command creates or opens the corresponding daily note, using the same `foam_template.filepath` rules as `:FoamDailyNote`. A command written as the sole content of a Markdown table cell (for example `| /tomorrow |`) also runs automatically and leaves the table structure intact.

Set `open_daily_note_on_startup = true` to open today's note automatically when Neovim starts, matching Foam's `foam.openDailyNote.onStartup` setting.

Following `[[Title]]` with `gx`, `:FoamFollowLink`, or LSP definition (`gd`) normally opens the matching note. With `create_missing_note = true` (the default), an unresolved link creates a note instead of just warning: the link title is sanitized into a filesystem-safe name, the `new-note` template (or the built-in default when no template file exists) is used, `title`/`date`/`tags` frontmatter is always ensured, and the new note is opened. Set `create_missing_note = false` to keep the old behavior.

`:FoamInsertLink github` (or `link_style = "github"`) inserts `[Title](relative/path.md)` with a URL-encoded path relative to the current note. Those links are clickable on GitHub, so a pushed note can navigate to its targets there. The default `wiki` style keeps `[[Title]]` plus a reference definition.

File listing, full-text search, fuzzy ranking, and the interactive picker are implemented in Lua over the in-memory index, so the default `picker_backend = "local"` starts no external process and needs no download. Set `picker_backend = "tools"` to use fd/rg/fzf, or `"auto"` to switch to them only above `picker_external_threshold` notes (2000 by default). When tools are actually needed and `auto_install_tools = true`, missing binaries are downloaded into `stdpath("data")/foam-aio/bin/<os>-<arch>` and reused offline. With `auto_install_tools = false`, foam-aio instead asks you to install them manually, run `:FoamInstallTools`, or stop prompting (that choice is remembered across sessions). Downloads are limited by `download_max_bytes`; failures are non-fatal and fall back to the Lua implementation. `link_picker = "unresolved"` (default) opens the picker only when `[[...]]` cannot be resolved by the index, `"always"` opens it for every follow, and `"off"` disables it. `:FoamFind [query]` uses the same picker to open any note directly.

## URL titles and smart paste

`:FoamResolveUrl` (alias `:FoamUrlTitle`) resolves HTTP(S) URLs without blocking the editor. On the cursor line, existing Markdown link labels are refreshed and bare URLs/autolinks/placeholders are turned into `[Title](url)` links (reference definitions get their quoted title updated or inserted). When the cursor line has no URL, the current buffer is scanned for placeholder links, reference definitions without titles, autolinks, and bare URLs. Pass `all` (`:FoamResolveUrl all`) to refresh every URL link in the buffer. Results are cached in memory, so repeated URLs share a single request.

`:FoamPaste` reads the system clipboard (or an optional explicit argument) and adapts to its content:

- **URLs** are inserted as `[url](url)` right away and the page title replaces the label asynchronously. Titles are extracted from `<title>`, `og:title`/`twitter:title`, or the first `<h1>`, with HTML entity decoding and common charset conversion.
- **Local image/video/audio/attachment files** are copied into `assets_dir` (default `assets`, relative to the workspace root) unless already inside it. Images become `![alt](relative/path)`, videos `<video controls src="..."></video>`, audio `<audio controls src="..."></audio>`, and other assets a Markdown link. Multiple file paths (one per line) are all imported. Links are relative to the note, URI-encoded, and previews rewrite them correctly.
- **Clipboard images** (screenshots) are saved as PNG in `assets_dir` when the clipboard has no text. Windows uses built-in PowerShell (`System.Windows.Forms.Clipboard`), Linux uses `wl-paste` or `xclip`, and macOS uses `pngpaste` when available.
- **Direct remote image/video/audio URLs** are downloaded asynchronously into `assets_dir` and replaced with the local markup when `paste_remote_assets = true`.
- **Other text** is inserted at the cursor unchanged.

Preview rendering accepts `<video>`/`<audio>` raw HTML tags with `controls`, `playsinline`, `preload`, `loop`, `autoplay`, `muted`, and `poster` attributes, and resolves percent-encoded local paths in media/link destinations.

## Markdown editing helpers

`markdown_editing = true` enables useful Markdown editing behavior inspired by common Neovim Markdown plugins:

- In insert mode, pressing Enter after a list item (`-`, `*`, `+`), ordered item (`1.`, `1)`), task item (`- [ ]`), or blockquote continues the marker (incrementing ordered numbers and resetting task checkboxes). Pressing Enter on an empty item removes the marker and exits the list. Fenced code blocks are left untouched.
- `:FoamToggleCheckbox` toggles `[ ]`/`[x]` on task lines in the cursor line or visual range, and converts plain list items into unchecked tasks.
- `:FoamToggleBold`, `:FoamToggleItalic`, `:FoamToggleCode`, `:FoamToggleStrike`, and `:FoamToggleHighlight` wrap or unwrap the word under the cursor or the visual selection with the corresponding inline markers. Use them from visual mode with `:FoamToggleBold` (range-aware) or map `require("foam-aio.edit").toggle_format("bold", { use_visual = true })`.

**Conflict avoidance:** with `avoid_plugin_conflicts = true` (the default), automatic editing keymaps are skipped if a known conflicting plugin is installed or loaded — including `img-clip.nvim`/`img-clip`, `markdown-paste-image.nvim`, `paste-image.nvim`, `md-img-paste.vim`, `mkdnflow.nvim`, `bullets.vim`, `autolist.vim`, `vim-markdown`, `table-mode`, and `markdown-toc` — and if the target mapping already exists. The explicit `:Foam*` commands remain available when keymaps are skipped, so you can choose whichever implementation you prefer. Set `markdown_editing = false` to disable the editing behavior entirely while keeping commands.

## Table editing

Place the cursor inside a Markdown table with a separator row (`| --- | --- |`) and use the `:FoamTable*` commands to insert or delete rows and columns. The separator row cannot be deleted; deleting the header promotes the first data row to the header.

`:FoamTableSetAlignment [left|center|right|none] [all]` changes the alignment of the column under the cursor. Append `all` to apply it to every column, or omit the alignment to pick one interactively. Escaped pipes (`\|`) inside cells are preserved.

## Unused assets and resource tracking

Run `:FoamCleanUnusedAssets` to scan every Markdown note in the workspace for image, video, audio, document, and other configured attachment references. It understands `![alt](path)`, `[text](path)`, reference definitions, `![[file.png]]` embeds, HTML media/link attributes (`src`, `href`, `poster`, `srcset`), include directives, autolinks, and frontmatter path values. Unreferenced resource files are moved into `<root>/unused-assets` (or `unused_assets_dir`); files are flattened there and name collisions get `-1`, `-2`, ... before the extension. Dot directories, `exclude_dirs`, and `unused-assets` itself are skipped.

With `track_assets_on_save = true`, saving a note also tracks resource references from its previous on-disk version. If an edit removes a reference, the resource is moved to `unused-assets` only when no other Markdown note references it. Those moved resources are tracked as pending deletions: undoing the edit (or typing the reference back) restores the file to its original path automatically, while leaving Neovim or changing the working directory finalizes pending deletions. `:FoamCleanUnusedAssets` archives files without scheduling them for automatic deletion.

## Table of contents

`:FoamTOC` (also `:FoamGenerateTOC` / `:FoamUpdateTOC`) inserts an indented Markdown list at the cursor, with links in the form `[Heading](#heading)`. Heading levels are reflected by two-space indentation, anchors are GitHub-style (Unicode is preserved; duplicate headings get `-1`, `-2`, ...), and headings inside frontmatter or fenced code blocks are ignored. Running it inside an existing TOC updates that TOC in place.

When `toc_auto_update = true` (the default), any recognisable TOC block in the note—contiguous list items whose links point to `#anchors`—is regenerated after heading edits (on `TextChanged` / leaving insert mode) and before saving. `toc_min_level` and `toc_max_level` limit which heading levels are included.

## Link reference definitions

With `link_definitions` set to `"withExtensions"` or `"withoutExtensions"` (the equivalent of Foam's `foam.edit.linkReferenceDefinitions`), saving a note automatically rebuilds reference definitions for its wiki links and always places them in the final block of the file. Links relative to the note are generated, fragments such as `#Heading` are preserved, existing titles on managed definitions are kept, and external, footnote, or Markdown reference-link definitions written by hand are left alone. Set it to `"none"` to remove definitions generated for wiki links, or `"off"` to disable this save hook.

## Formatting

With `format_on_save = true` (the default), Markdown buffers are formatted on `BufWritePre`. Run `:FoamFormat` to format without saving, or `:FoamFormatToggle off` / `:FoamFormatToggle on` to control the save hook at runtime. `:FoamFormatToggle` with no argument flips the current value.

The built-in formatter runs in Lua and leaves fenced code blocks untouched. Rules can be disabled individually in `format`:

- `trim_trailing_whitespace` — remove trailing spaces; `preserve_hard_breaks` keeps Markdown's two-space line breaks.
- `ensure_final_newline` — guarantee a trailing newline.
- `normalize_headings` — collapse extra spaces after `#` and normalize `#Title` to `# Title`.
- `max_blank_lines` — collapse long runs of blank lines (set to `0` to disable).
- `normalize_table_pipes` — opt-in; add leading/trailing pipes and align column widths (padding short cells and shrinking over-wide ones).

## Live preview

Run `:FoamPreview` to render the current Markdown buffer in your default browser and keep it refreshed as you type. Foam starts a small local HTTP server (loopback only), opens the page, and pushes updates on `TextChanged`, `TextChangedI`, and `BufWritePost`.

The renderer is built in, so no external Markdown tool is required. It covers headings, fenced code, inline code, bold/italic/strikethrough, blockquotes, lists, tables, links, autolinks, images, and wiki links (resolved through the index, with unresolved links highlighted), plus the extensions below.

```lua
require("foam-aio").setup({
  preview_host = "127.0.0.1",
  preview_port = 0, -- 0 picks a free port
  preview_refresh_ms = 400, -- how often the page polls for changes
})
```

### Preview styles

The preview includes themes `auto` (follows the system scheme), `github`, `github-dark`, `academic`, `minimal`, and `newspaper`. All styling is driven by CSS variables, so custom CSS can override individual pieces (for example `--foam-font`, `--foam-width`, or `--foam-link`).

Click the **Style** button in the lower-right corner of the preview to open the style panel. It shows the active theme and custom CSS, lets you switch themes instantly, and offers:

- **Apply** — apply the selected theme and CSS to the current page without saving.
- **Save** — write the theme and CSS to `preview_style_file` (`.foam/preview.css` by default) so they survive the next preview start.
- **Reset** — clear the CSS and return the theme to `auto` (not saved until you press Save).

Set `preview_style_file = false` to allow in-memory edits only. `preview_theme` and `preview_custom_css` provide the initial values when no saved style file exists.

### Extended preview syntax

- **Math**: `$E=mc^2$` for inline formulas, `$$...$$` for display formulas (single-line or fenced by `$$` lines). Rendered with KaTeX.
- **Diagrams**: a ```` ```mermaid ```` fence renders a Mermaid diagram.
- **Charts**: a ```` ```chart ```` fence takes a Chart.js JSON configuration and renders a canvas chart.
- **Slides**: add `foam_slides: true` to the frontmatter; each `---` horizontal rule starts a new reveal.js slide.
- **Code**: fence info strings accept a language (`` ```lua ``), `numbers` / `nonumbers`, `{2,4-6}` to highlight lines, and the run marker (`run` by default). Language-aware highlighting uses the bundled offline tokenizer; inline `` `code` `` uses a quick language guess and falls back to plain text. JavaScript blocks marked `run` execute in the browser; other languages are copied to the clipboard. Change the marker with `preview_code_run_marker`.
- **Media**: `![clip](media/clip.mp3)` and common audio/video extensions render `<audio>` / `<video>` players. Relative paths are served from the workspace root by the preview server.
- **Include**: `<!-- include: notes/part.md -->` inserts another file before rendering. Paths are relative to the including file, recursion is limited by `preview_include_max_depth`, and paths outside the workspace are rejected.
- **Task lists**: `- [ ]` and `- [x]` render disabled checkboxes.
- **Emoji**: GitHub-style shortcodes such as `:smile:`, `:heart:`, and `:+1:` render as emoji.
- **Super/subscript and highlight**: `x^2^`, `H~2~O`, `==important==`, and `<mark>important</mark>` render as `<sup>`, `<sub>`, and `<mark>`.
- **GitHub HTML**: whitelisted raw tags such as `<details><summary>More</summary>...</details>`, `<kbd>`, `<sub>`, `<sup>`, and simple tables render as HTML; unsafe tags and attributes are escaped or dropped.
- **Footnotes**: `[^1]` references with `[^1]: note text` definitions are collected into a numbered footnote section with back-links.
- **Abbreviations**: `*[HTML]: Hyper Text Markup Language` makes later occurrences of `HTML` show the definition on hover.
- **Alerts**: quoted `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, and `[!CAUTION]` render as colored callouts.
- **Definition lists**: a term line followed by `: definition` lines renders as `<dl>`.
- **Links and images**: bare URLs become links, and `![alt](src "title")` sets the image title.

KaTeX, Mermaid, Chart.js, and reveal.js are downloaded once into the foam-aio cache and served from the local preview server, so the preview works offline after the first successful download. Set `preview_offline_assets = false` to keep using CDN URLs, or `preview_enhanced = false` to skip these libraries entirely (formulas, diagrams, and chart JSON remain readable as text). Run `:FoamDownloadAssets` or `:FoamUpdateTools assets` to refresh them. `require("foam-aio.preview").render(md, { base_dir = ... })` returns the rendered HTML and a slides flag without starting the server.

Stop the preview with `:FoamPreviewStop`. The server shuts down automatically when Neovim exits.

## Diagnostics

With `diagnostics = true` (the default), Foam publishes unresolved wiki links and missing reference-definition targets through `vim.diagnostic`, so they appear exactly like LSP diagnostics (virtual text, signs, `:lua vim.diagnostic.setloclist()`). Diagnostics are refreshed on `BufEnter`, `BufReadPost`, and `BufWritePost`.

Use `:FoamCheckLinks` to collect the same problems into the quickfix list.

## Template variables

Template frontmatter is kept compatible with Foam:

```markdown
---
foam_template:
  description: Daily Note in daily directory
  filepath: '/daily/$FOAM_DATE_YEAR/$FOAM_DATE_MONTH/$FOAM_DATE_YEAR-$FOAM_DATE_MONTH-$FOAM_DATE_DATE.md'
---
---
type: daily-note
tags: none
---

# $FOAM_DATE_YEAR-$FOAM_DATE_MONTH-$FOAM_DATE_DATE ($FOAM_DATE_DAY_NAME_SHORT)
```

Supported placeholders include:

- `$FOAM_TITLE`
- `$FOAM_DATE_YEAR`, `$FOAM_DATE_YEAR_SHORT`
- `$FOAM_DATE_MONTH`, `$FOAM_DATE_DATE`
- `$FOAM_DATE_DAY_NAME`, `$FOAM_DATE_DAY_NAME_SHORT`
- `$FOAM_DATE_MONTH_NAME`, `$FOAM_DATE_MONTH_NAME_SHORT`
- `$FOAM_DATE_ISO` — `YYYY-MM-DD`
- `$FOAM_DATE_FORMATTED`, `$FOAM_TIME`, `$FOAM_DATETIME` — locale/region formatted
- `${CURRENT_YEAR}`, `${CURRENT_MONTH}`, `${CURRENT_DATE}`
- `${CURRENT_DAY_NAME}`, `${CURRENT_DAY_NAME_SHORT}`
- `${CURRENT_DATE_FORMATTED}`, `${CURRENT_TIME}`, `${CURRENT_DATETIME}`
- `$CURRENT_YEAR`, `$CURRENT_MONTH`, `$CURRENT_DATE`
- `$CURRENT_DAY_NAME`, `$CURRENT_DAY_NAME_SHORT`
- `$CURRENT_DATE_FORMATTED`, `$CURRENT_TIME`, `$CURRENT_DATETIME`

### Region and date formats

By default weekday/month names and `%x` / `%X` / `%c` use the system locale, so generated names match the machine running Neovim. You can override the region globally, in a template, or in the current note's frontmatter:

```lua
require("foam-aio").setup({
  region = {
    locale = "de_DE.UTF-8",
    date_format = "%d.%m.%Y",
    time_format = "%H:%M",
    datetime_format = "%c",
    timezone = "+01:00",
    week_start = 1, -- 1 = Monday, 7 = Sunday
  },
})
```

```markdown
---
locale: de_DE.UTF-8
date_format: "%d.%m.%Y"
time_format: "%H:%M"
timezone: +01:00
week_start: 1
---
```

Frontmatter keys override the global `region` table; template frontmatter overrides the global setting, and the current buffer's frontmatter overrides the template. `foam_locale`, `foam_date_format`, `foam_time_format`, `foam_datetime_format`, `foam_timezone`, and `foam_week_start` are accepted as aliases. The locale is applied temporarily around date formatting and restored immediately, so other plugins keep their locale.

`timezone` accepts system defaults (`Z`, `UTC`), fixed offsets such as `+08:00` or `-0500`, or nothing for the system zone. `week_start` affects relative weekday snippets such as `/monday`.

## Tools and updates

Most tooling is plain Lua over the in-memory index. External binaries are optional accelerators, downloaded only when configured and cached locally. Before downloading anything, the plugin reuses a compatible command that is already installed on the system:

| Tool | Used for | Local implementation | System fallback |
| --- | --- | --- | --- |
| `fd` / `fdfind` | Fast note file listing | Index-backed `list_files` | `find` (Unix only) |
| `rg` | Full-text note search | Index-backed `search_files` | `grep` |
| `fzf` | Candidate ranking and interactive picker | Lua fuzzy ranking + native floating picker | — |

Resolution order is: an explicit `tool_paths` entry, a previously cached binary, then the system command (and its fallback). The fallbacks only use portable flags (`grep -rIl -i -F` with results filtered by extension in Lua, `find -type f -iname …`), and any failure falls back to the Lua implementation, so older or non-GNU tools still work. On Windows, `find.exe` is rejected because it searches file contents rather than listing files; a real GNU `find` from mingw/Git Bash is detected via `--version` and used.

- `:FoamInstallTools [name]` downloads a missing tool (or all three) when no compatible command exists.
- `:FoamUpdateTools [all|tools|assets]` queries the GitHub releases API for the newest tags, force-refreshes cached binaries, and refreshes preview assets. The default is `all`; use `tools` or `assets` for one group.
- `:FoamToolsStatus` prints resolved paths (or system fallbacks) and versions.
- `:FoamDownloadAssets` caches the preview libraries without touching the CLI tools.

Downloads use `curl` (or `wget` / PowerShell on Windows), `tar` and PowerShell `Expand-Archive` where available, and skip files larger than `download_max_bytes`. Versions are recorded in `.versions.json` next to the cached binaries. Every cached file is reused without network access, so updating is the only operation that needs a connection.

### Custom paths and sources

If your network is slow or unavailable, you can point the plugin at tools you already have or at archives you prepared elsewhere:

```lua
require("foam-aio").setup({
  picker_backend = "tools",
  tool_paths = {
    fd = "/opt/bin/fd",              -- used directly, no download
    rg = "C:/tools/rg.exe",
  },
  tool_sources = {
    fzf = "D:/offline/fzf-0.56.3-windows_amd64.zip", -- local archive
    -- or any mirror: "https://mirror.example/fzf.tar.gz"
  },
  asset_sources = {
    ["katex.js"] = "D:/offline/katex.min.js",
  },
  tools_dir = "D:/foam-cache", -- where downloaded binaries are installed
})
```

- `tool_paths` takes priority over the cache and `PATH`. Point a key at an existing executable to skip downloads entirely.
- `tool_sources` / `asset_sources` accept full URLs, `file://` URLs, or plain local paths (including `~/`). Local archives are copied and extracted; a local source that is itself an executable (`fd`, `rg.exe`, `fzf`) is copied straight into the cache.
- `:FoamInstallTools` / `:FoamUpdateTools` work with these sources too, so a machine without internet can be provisioned from a USB drive or an internal mirror.
- Use `:FoamToolsStatus` to check which path and source each tool resolved to.

## Notes on compatibility

- All commands keep the `:Foam*` prefix; the plugin/module name is `foam-aio`.
- The plugin does not rewrite the `.foam` directory name, the `foam_template` frontmatter key, or the `$FOAM_*` placeholder names in your notes.
- The generated graph is a static HTML page with a simple circular layout. It is not the interactive Foam graph panel.
- Other VS Code extensions from `.vscode/extensions.json`, such as Prettier and todo-tree highlights, are outside the scope of this plugin. Basic Markdown table editing is covered by the `:FoamTable*` commands.
- The index is built in memory and refreshed after writes. Use `:FoamRefresh` if files change outside Neovim.
