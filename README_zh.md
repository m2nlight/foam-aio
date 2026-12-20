# foam-aio.nvim

`foam-aio.nvim` 是一个面向 Neovim 的一体化个人知识管理（Foam/Markdown）插件。它复用现有 Foam 工作区的 Markdown 文件、`.foam/templates` 目录、引用式链接定义以及 `$FOAM_*` 模板变量，同时把日常编辑工作流搬进 Neovim。无需任何外部 Neovim 插件依赖。

它并不是对整个 VS Code Foam 扩展的重写，而是聚焦于日常笔记所需的核心子集：wiki 链接、反向链接、标签、模板、每日笔记、搜索、链接维护、类 LSP 诊断、简单的图谱视图、可离线的实时预览，以及本地缓存的 CLI 工具。

当前版本：`0.1.0`。运行 `:FoamVersion` 可查看已安装副本的版本号与描述，或通过 Lua 读取 `require("foam-aio").version` / `require("foam-aio").description`。

## 功能特性

- Wiki 链接：`[[Note]]`、`[[Note|Alias]]`、`[[Note#Heading]]` 以及 `[[Note^block-id]]`
- 引用式链接定义，例如 `[Title]: <notes/2026/08/Note.md> "Title"`
- URI 编码路径，支持空格、`+` 以及百分号编码的 UTF-8 字符
- 在 quickfix 列表中展示反向链接
- Frontmatter 标签以及按标签列出笔记
- 针对笔记标题和正文的全文搜索
- 基于 `.foam/templates/*.md` 创建模板
- 通过 `foam_template.filepath` 生成每日笔记
- 占位符替换：`$FOAM_TITLE`、`$FOAM_DATE_*`、`${CURRENT_*}` 以及 `$CURRENT_*`
- 通过 Neovim 内置 omnifunc 补全 `[[` 与斜杠命令，自动接入 nvim-cmp，并提供 blink.cmp source
- `/today`、`/day` 斜杠命令，可补全并打开今日每日笔记
- 插入 wiki 链接并自动追加其引用定义
- 插入可在 GitHub 上点击的 `[Title](relative/path.md)` 链接
- 跟随未解析的 `[[wiki link]]` 时使用 `new-note` 模板创建带 `title`/`date`/`tags` 头信息的笔记
- 使用 `fd`/`rg` 候选与 `fzf` 排序/选择来定位 wiki 链接目标
- 通过 `vim.diagnostic` 对未解析链接与缺失定义目标提供诊断
- 重命名笔记，并在整个工作区更新 wiki 链接与引用定义
- 生成静态 HTML 笔记链接图谱
- 浏览器实时 Markdown 预览，编辑时自动刷新
- 预览扩展：KaTeX 数学公式、Mermaid 图表、Chart.js 图表、reveal.js 幻灯片
- 内置预览主题，以及浏览器内的样式面板（查看/编辑 CSS、切换样式）
- 带行号的围栏代码、高亮行、可配置的运行标记
- 预览中的音频、视频、图片、任务列表与 `<!-- include: path -->` 文件包含
- Markdown 扩展：emoji 短代码、上标/下标、`==highlight==`、`<mark>`、脚注、缩写、告警与定义列表
- 预览中的 GitHub 风格原始 HTML：`<details>/<summary>`、`<kbd>`、表格、链接等白名单标签
- 离线语法高亮：围栏代码按语言高亮，行内 `` `code` `` 采用快速猜测高亮
- 常见语法的补全：`==`、`<mark>`、`<details>`、围栏代码、表格、任务、数学公式、脚注等
- 浮动 **标签面板**，支持过滤、笔记计数与快速跳转（frontmatter 标签加行内 `#tag`）
- 本地 Lua 实现的文件列表、全文搜索、模糊排序与选择器；可选缓存的 `fd`/`rg`/`fzf` 用于大型知识库（Windows、Linux、macOS）
- 可下载的预览资源（KaTeX、Mermaid、Chart.js、reveal.js），首次下载后本地提供
- `:FoamUpdateTools` 检查 GitHub 发布并刷新缓存的工具/资源
- 可选的保存时 Markdown 格式化，规则可单独开关；`:FoamFormat` 按需格式化
- 清理未使用的图像/视频/附件资源到 `unused-assets`（重名增加数字后缀）
- 保存时资源跟踪：移除引用的资源移入 `unused-assets`，撤销时恢复，退出 Neovim 或切换工作目录时完成清理
- 异步解析 HTTP(S) URL 标题（`:FoamResolveUrl`）：更新已有链接文本、引用定义标题、自动链接以及裸 URL
- 智能粘贴（`:FoamPaste`）：将本地图像/视频/音频/附件文件及剪贴板截图保存到 `assets_dir`，生成 Markdown 图片或 HTML `<video>`/`<audio>` 标记；粘贴 URL 时异步解析页面标题，直接指向远程媒体资源的 URL 可缓存到本地
- Markdown 编辑辅助：Enter 智能续写列表/任务/引用、切换任务复选框、行内粗体/斜体/代码/删除线/高亮切换
- 防冲突键位：检测已有插入模式映射以及常见 Markdown 插件（`img-clip.nvim`、`markdown-paste-image.nvim`、`mkdnflow.nvim`、`bullets.vim`、`autolist.vim`、`vim-markdown` 等），避免覆盖它们的编辑行为
- 在光标处生成带缩进和超链接的目录，标题变化时自动更新
- 保存时自动更新 `foam.edit.linkReferenceDefinitions` 对应的引用定义，并始终放在文件最后一块
- Markdown 表格编辑：插入/删除行列、设置列对齐
- 无 Neovim 插件依赖；Neovim 0.10+ 即可

## 灵感来源

Foam 证明了本地纯 Markdown 文件夹可以成为持久耐用的个人知识库。Obsidian 普及了反向链接、每日笔记、标签和图谱视图的日常用法。Neovim 的 Lua 插件 API 让我们无需离开编辑器即可复刻这些工作流中有用的部分。

`foam-aio.nvim` 同样受到 `obsidian.nvim`、`telekasten.nvim` 与 `markdown-oxide` 的启发。与这些项目相比，它刻意保持自包含：它读取本工作区已有的 `.foam` 布局与引用式定义，而不是要求一套全新的知识库格式。

和 Foam 一样，本插件把纯 Markdown 文件视为持久耐用的材料：它们保持自身形态，同时又易于重新塑形。

## 安装

通过调用 `require("foam-aio").setup()` 来初始化插件。它会注册所有 `:Foam*` 命令与 autocmd，并在 Markdown 缓冲区上启动进程内 LSP 客户端。

插件会懒加载较重的子模块——预览渲染器、语法高亮、工具/下载器、选择器、标签面板与表格编辑器都只在首次用到对应功能时才被 `require`——因此 `setup()` 本身保持轻快。

使用 `lazy.nvim`（或 LazyVim 的 `lua/plugins/`）：

```lua
{
  -- 由于模块名是 "foam-aio"，而仓库目录拼写可能不同，因此必须指定 "main"。
  "m2nlight/foam-aio.nvim",
  main = "foam-aio",
  -- 为了获得最快的启动速度，可延迟加载（任选一种触发方式）：
  event = "VeryLazy",          -- Neovim 完全加载后再加载（推荐）
  -- ft = "markdown",          -- 仅在打开 Markdown 缓冲区时加载
  -- cmd = "FoamDailyNote",    -- 首次执行 :Foam* 命令时加载
  opts = {
    -- 可选。默认情况下 Foam 会从当前缓冲区向上查找 .foam、
    -- README.md + notes 或 .git + notes 来发现根目录。
    -- 空文件夹以及只有 README.md 的文件夹也会被视为根目录。
    root = "/path_to_notebook/",
  },
}
```

传入 `opts` 会让 lazy.nvim 自动调用 `require("foam-aio").setup(opts)`；省略它则使用默认值。使用本地目录：

```lua
{
  dir = "/path/to/foam-aio.nvim",
  main = "foam-aio",
  opts = {},
}
```

不使用插件管理器：

```lua
vim.opt.rtp:append("/path/to/foam-aio.nvim")
require("foam-aio").setup()
```

`setup()` 是幂等的：它每次都会重新应用依赖配置的 autocmd，因此再次以不同选项调用（例如 `lazy.nvim` 配置变更后）能够正确更新 `diagnostics`、`keymaps`、`format_on_save`、`open_daily_note_on_startup` 与 `enable_lsp`。

执行 `:FoamInit [dir]` 可初始化新工作区：它会写入 `.foam/foam-aio.json` 默认配置、包含笔记索引与日记的起始 `README.md`、`.foam/templates` 中的 `daily-note.md` 与 `new-note.md` 模板，以及忽略 `unused-images/` 与 `unused-assets/` 的 `.gitignore`。已有的 `README.md`、`.gitignore` 和模板文件不会被覆盖。

### LazyVim

使用 LazyVim 时，把下面的配置放到 `~/.config/nvim/lua/plugins/foam-aio.lua`（Windows 上为 `%LOCALAPPDATA%\nvim\lua\plugins\foam-aio.lua`）：

```lua
return {
  "m2nlight/foam-aio",
  main = "foam-aio",
  event = "VeryLazy",
  opts = {
    -- root = vim.fn.expand("~/Notes"), -- 可选；默认自动发现
  },
  -- 可选的键位示例。Foam 已在 Markdown 缓冲区绑定 `gx`，
  -- LazyVim 默认的 `gd`/`gr`/`K`/`<leader>cr` 通过进程内 LSP 客户端工作
  -- （见下方的 LSP 集成章节）。
  keys = {
    { "<leader>ff", "<cmd>FoamFind<CR>",      desc = "Foam: find note" },
    { "<leader>fb", "<cmd>FoamBacklinks<CR>", desc = "Foam: backlinks" },
    { "<leader>fn", "<cmd>FoamNewNote<CR>",   desc = "Foam: new note" },
    { "<leader>fd", "<cmd>FoamDailyNote<CR>", desc = "Foam: daily note" },
  },
}
```

LazyVim 把 `<leader>cf` 绑定到 `conform.nvim`，它以独立进程运行格式化器，无法调用 Foam 的进程内 Lua 格式化器。若想保留该键位并让 Markdown 使用 Foam，可按 [LSP 集成](#lsp-集成) 章节所示在 Markdown 缓冲区重新映射，或直接使用 `:FoamFormat` / `gq`。Foam 会在检测到 nvim-cmp 时自动注册补全源；详见[补全插件集成](#补全插件集成)以及 blink.cmp 配置。

## 配置

所有选项均为可选：

```lua
require("foam-aio").setup({
  root = nil,
  templates_dir = ".foam/templates",
  region = {}, -- 日期/时间的地区与格式；默认使用系统地区
  notes_extensions = { "md", "markdown" },
  exclude_dirs = {
    ".git",
    ".foam/templates",
    "foam.nvim",
    "foam-aio.nvim",
    "node_modules",
    "vendor",
  },
  link_definitions = "withExtensions", -- "off"、"withExtensions"、"withoutExtensions" 或 "none"
  add_definition_on_insert = true,
  unused_assets_dir = "unused-assets",
  assets_dir = "assets", -- 通过 :FoamPaste 保存的资源目录
  url_title_timeout = 15, -- 单个 URL 标题请求的超时时间（秒）
  url_title_user_agent = "Mozilla/5.0 (compatible; foam-aio.nvim)",
  paste_clipboard_image = true, -- 将剪贴板图片保存到 assets_dir
  paste_remote_assets = true, -- 将直接指向远程图片/视频/音频的 URL 下载到 assets_dir
  markdown_editing = true, -- 智能列表换行、复选框与行内格式命令
  avoid_plugin_conflicts = true, -- 检测到冲突插件或已有映射时跳过自动键位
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
  create_missing_note = true, -- 使用 new-note 模板创建未解析链接
  open_daily_note_on_startup = false,
  link_style = "wiki", -- "wiki" 或 "github"
  link_picker = "unresolved", -- "unresolved"、"always" 或 "off"
  graph_file = ".foam/graph.html",
  keymaps = true,
  diagnostics = true,
  enable_lsp = true, -- 将进程内 LSP 客户端附加到 Markdown 缓冲区
  format_on_save = true, -- 保存前格式化 Markdown
  format = {
    trim_trailing_whitespace = true,
    preserve_hard_breaks = true,
    ensure_final_newline = true,
    normalize_headings = true,
    max_blank_lines = 2,
    normalize_table_pipes = false,
  },
  preview_host = "127.0.0.1",
  preview_port = 0, -- 0 = 自动挑选空闲端口
  preview_refresh_ms = 400,
  preview_enhanced = true, -- 从 CDN 加载 KaTeX/Mermaid/Chart.js/reveal.js
  preview_code_line_numbers = true,
  preview_code_run_marker = "run",
  preview_include_max_depth = 4,
  preview_theme = "auto", -- auto、github、github-dark、academic、minimal、newspaper
  preview_custom_css = "", -- 初始自定义 CSS
  preview_style_file = ".foam/preview.css", -- 由预览面板保存
  preview_code_highlight = true, -- 围栏代码的离线语法高亮
  preview_inline_code_highlight = "guess", -- "guess" 或 "none"
  preview_offline_assets = true, -- 缓存预览资源以支持离线使用
  picker_backend = "local", -- "local"、"tools" 或 "auto"
  picker_external_threshold = 2000, -- "auto" 在笔记数超过该值后切换为外部工具
  auto_install_tools = true, -- false 时改为提示而非下载
  tools_dir = nil, -- 默认 stdpath("data")/foam-aio
  tool_paths = {}, -- 显式指定可执行文件，例如 { fd = "/opt/bin/fd" }
  tool_sources = {}, -- 每个工具的 URL 或本地压缩包路径（镜像/离线部署）
  asset_sources = {}, -- 每个资源的 URL 或本地文件路径
  download_max_bytes = 16 * 1024 * 1024, -- 跳过异常大的下载
  tags_panel = { width = 52, height = 18 },
})
```

`link_definitions` 对应 Foam 的 `foam.edit.linkReferenceDefinitions` 设置：`"withExtensions"` 在生成的引用定义中保留文件扩展名，`"withoutExtensions"` 省略扩展名，`"none"` 移除为 wiki 链接生成的定义，`"off"` 关闭自动管理（默认值为 `"withExtensions"`）。同样接受 Foam 风格的别名 `edit = { link_reference_definitions = ... }` 或 `foam = { edit = { linkReferenceDefinitions = ... } }`。

若你希望自定义映射，可将 `keymaps` 设为 `false`。

将 `diagnostics` 设为 `false` 可关闭针对未解析链接与缺失定义目标的自动 `vim.diagnostic` 报告。

## 命令

所有用户命令均使用 `:Foam*` 前缀；工具本身名为 `foam-aio`。

| 命令 | 描述 |
| --- | --- |
| `:FoamFollowLink` | 跟随光标下的 wiki 链接。 |
| `:FoamOpenLink [edit\|split\|vsplit\|tabedit]` | `:FoamFollowLink` 的别名。 |
| `:FoamInsertLink [wiki\|github]` | 选择一篇笔记并插入 wiki 链接（含引用定义）或可在 GitHub 点击的链接。 |
| `:FoamInsertGithubLink` | `:FoamInsertLink github` 的快捷方式。 |
| `:FoamResolveUrl [all]` | 异步解析 HTTP(S) URL 标题并更新 Markdown 链接文本（别名：`:FoamUrlTitle`）。不带 `all` 时处理光标所在行或缓冲区中的占位链接；`all` 更新所有 URL 链接。 |
| `:FoamPaste [text\|url\|path]` | 剪贴板智能粘贴：把资源保存到 `assets_dir` 并插入 Markdown/视频/音频标记；粘贴 URL 时异步解析标题。显式参数会绕过剪贴板。 |
| `:FoamToggleCheckbox` | 切换光标所在行或可视选区的任务列表复选框。 |
| `:FoamToggleBold` / `:FoamToggleItalic` / `:FoamToggleCode` / `:FoamToggleStrike` / `:FoamToggleHighlight` | 为光标下的单词或可视选区切换对应的行内 Markdown 格式标记。 |
| `:FoamBacklinks` | 在 quickfix 列表中展示当前笔记的反向链接。 |
| `:FoamTags [tag]` | 选择一个标签，或展示带有给定标签的笔记。 |
| `:FoamSearch [query]` | 搜索笔记标题与正文。 |
| `:FoamNewNote [title]` | 基于模板创建笔记。 |
| `:FoamDailyNote [date]` | 创建或打开每日笔记。支持 `today`、`yesterday`、`tomorrow`、`+1`、`-1` 或 `YYYY-MM-DD`。 |
| `:FoamSlash /today\|/day` | 直接执行一条斜杠命令。 |
| `:FoamCheckLinks` | 列出未解析的 wiki 链接与缺失的定义目标。 |
| `:FoamFind [query]` | 使用 fd/rg 候选与 fzf 选择来查找并打开笔记。 |
| `:FoamRename [new-name]` | 重命名当前笔记并更新整个工作区的链接。 |
| `:FoamGraph` | 写入 `.foam/graph.html` 并用系统查看器打开。 |
| `:FoamPreview` | 为当前缓冲区启动浏览器实时预览。 |
| `:FoamPreviewStop` | 停止浏览器实时预览。 |
| `:FoamRefresh` | 下次使用时清除并重建内存索引。 |
| `:FoamTableInsertColumn` | 在光标所在列之后插入空列。 |
| `:FoamTableDeleteColumn` | 删除光标所在列。 |
| `:FoamTableInsertRow` | 在光标所在行之后插入空行。 |
| `:FoamTableDeleteRow` | 删除光标所在行。 |
| `:FoamTableSetAlignment [left\|center\|right\|none] [all]` | 设置当前列的对齐方式；加 `all` 应用到所有列；省略时交互选择。 |
| `:FoamTagsPanel [filter]` | 打开浮动标签面板（`CR` 查看笔记、`o` 打开、`f` 过滤、`r` 刷新、`q` 关闭）。 |
| `:FoamInstallTools [fd\|rg\|fzf]` | 将缺失的工具下载到本地缓存（省略参数则安装全部）。 |
| `:FoamToolsStatus` | 显示解析出的工具路径、缓存版本与缓存目录。 |
| `:FoamDownloadAssets` | 缓存 KaTeX/Mermaid/Chart.js/reveal.js 以支持离线预览。 |
| `:FoamUpdateTools [all\|tools\|assets]` | 检查 GitHub 发布并强制刷新缓存的工具和/或资源。 |
| `:FoamFormat` | 立即格式化当前 Markdown 缓冲区。 |
| `:FoamFormatToggle [on\|off]` | 切换保存时格式化，或显式设置。 |
| `:FoamCleanUnusedAssets` | 将未被引用的图像/视频/附件移动到 `unused-assets`（别名：`:FoamCleanupUnusedAssets`、`:FoamCleanUpUnusedAssets`）。 |
| `:FoamTOC` | 在光标处生成目录，或更新光标所在的目录（别名：`:FoamGenerateTOC`、`:FoamUpdateTOC`）。 |
| `:FoamVersion` | 显示插件版本号与描述。 |
| `:FoamInit [dir]` | 在 `dir` 目录（默认为当前目录）初始化 Foam 工作区：生成 `.foam/foam-aio.json` 默认配置、起始 `README.md`、`.foam/templates` 中的 `daily-note.md` 与 `new-note.md` 模板，以及忽略 `unused-images/` 与 `unused-assets/` 的 `.gitignore`。已有的 `README.md`、`.gitignore` 和模板不会被覆盖。 |

## 键位映射与补全

当 `keymaps = true` 时，仅当 `gx` 尚未被映射时，Foam 才会在 Markdown 缓冲区中设置 `gx`。它还会设置缓冲区的 `omnifunc`，并在插入模式 `<CR>` 尚未映射且未检测到冲突的 Markdown 插件时安装缓冲区级的智能列表续写映射（见下文）。

输入 `[[` 并按下 `<C-x><C-o>` 即可补全笔记标题与链接定义标签。输入 `/` 时会在录入过程中自动弹出斜杠命令候选，Markdown 表格单元格内同样适用；`<C-x><C-o>` 仍可随时手动唤起。当 nvim-cmp 或已注册的 blink.cmp source 生效时，候选由这些插件的界面呈现，而不再使用内置弹窗。常见语法触发器也可补全：`==`、`<m`、`<d`、`` ``` ``、`` ```m ``、`|`、`- [`、`>`、`$$`、`[^`、`#` 与 `<!--`。例如输入 `==` 并按下 `<C-x><C-o>` 可插入 `==highlight==`，输入 `<d` 可插入 `<details>/<summary>` 块。

你也可以自行映射命令：

```lua
vim.keymap.set("n", "<leader>lf", "<cmd>FoamFollowLink<CR>")
vim.keymap.set("n", "<leader>lb", "<cmd>FoamBacklinks<CR>")
vim.keymap.set("n", "<leader>ld", "<cmd>FoamDailyNote<CR>")
vim.keymap.set("n", "<leader>mp", "<cmd>FoamPaste<CR>")
vim.keymap.set("n", "<leader>mu", "<cmd>FoamResolveUrl<CR>")
vim.keymap.set("x", "<leader>mb", ":FoamToggleBold<CR>")
```

### 补全插件集成

当检测到 `nvim-cmp` 时，Foam 会自动注册名为 `foam` 的 LSP 风格补全源，并把它加入已有 sources，而不覆盖你的其他配置。每次打开 Markdown 缓冲区都会重试注册，因此补全插件晚于 Foam 初始化也能接入。该源通过 cmp 界面提供 `[[` 笔记链接、斜杠命令和常用语法片段。只有当 `foam` 确实出现在 cmp 的有效 sources 中时，Foam 才让出内置斜杠弹窗；否则内置弹窗仍可用。也可手动调用 `require("foam-aio.completion").cmp_source()` 注册。

对于 `blink.cmp`，可注册随插件提供的 source 模块：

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

如果只希望在 Markdown 缓冲区启用，可改为在 `sources.per_filetype.markdown` 中加入 `foam`，并配合 `inherit_defaults = true` 保留默认源。

## LSP 集成

当 `enable_lsp = true`（默认）时，Foam 会把一个轻量的进程内 LSP 客户端附加到 Markdown 缓冲区，使标准的 `vim.lsp.buf.*` 命令——以及所有调用它们的编辑器快捷键，包括 LazyVim 的默认映射——都能在笔记上直接工作，而无需真正的语言服务器：

| 标准 LSP 命令 | LazyVim 键位 | Foam 行为 |
| --- | --- | --- |
| `vim.lsp.buf.definition` | `gd` | 跳转到光标下 `[[wiki link]]`（或该行的引用定义）指向的目标笔记；当 `create_missing_note = true` 时，未解析链接会使用 `new-note` 模板创建目标笔记。 |
| `vim.lsp.buf.declaration` | `gD` | 与定义跳转相同。 |
| `vim.lsp.buf.type_definition` | `gT` | 与定义跳转相同。 |
| `vim.lsp.buf.implementation` | `gI` | 与定义跳转相同。 |
| `vim.lsp.buf.references` | `gr` | 在 quickfix 列表中展示笔记或链接目标的反向链接。 |
| `vim.lsp.buf.hover` | `K` | 展示解析出的标题、相对路径与标签。 |
| `vim.lsp.buf.rename` | `<leader>cr` / `F2` | 重命名笔记，并在整个工作区更新 wiki 链接与引用定义。 |
| `vim.lsp.buf.format` | `<leader>cf`（见下） | 使用内置 Markdown 格式化器格式化缓冲区。 |
| `vim.lsp.buf.document_symbol` | `<leader>cO` | 将 Markdown 标题作为文档符号列出。 |
| `vim.lsp.buf.workspace_symbol` | `<leader>cs` | 列出整个工作区的笔记标题。 |

该客户端完全在进程内运行（无外部服务器或进程），通过读取内存索引与当前缓冲区来应答请求，并协商 `positionEncoding = "utf-8"`，因此即使在中文等 CJK 文本附近，链接解析也能做到字节级准确。如果你同时运行了专门的 Markdown 语言服务器（例如 `marksman`），两个客户端可以共存，结果会合并；也可以设置 `enable_lsp = false` 只保留你自己的服务器。

LazyVim 的 `<leader>cf` 绑定到 `conform.nvim`，它把格式化器作为独立进程运行，因此无法直接调用 Foam 的进程内 Lua 格式化器。若想继续使用该快捷键并让 Markdown 走 Foam，可在 Markdown 缓冲区把它重映射到 LSP 格式化路径：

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

也可以把 `gq`/`gqq` 映射到 `vim.lsp.buf.format()`，或直接运行 `:FoamFormat`。

## 斜杠命令与链接

支持 Foam 的日期片段。在 Markdown 缓冲区输入 `/` 并按下 `<C-x><C-o>` 即可补全；当单独成行输入时，命令也会自动执行。nvim-cmp 用户可从 `foam` source 获得相同候选。`:FoamSlash /tomorrow` 可无需在缓冲区输入而直接执行。

| 片段 | 目标日期 |
| --- | --- |
| `/day`、`/today` | 今天 |
| `/tomorrow`、`/yesterday` | 明天 / 昨天 |
| `/monday` … `/sunday` | 该星期的下一次出现 |
| `/+Nd`、`/-Nd` | 今天之后 / 之前的 N 天 |
| `/+Nw`、`/-Nw` | 今天之后 / 之前的 N 周 |
| `/+Nm`、`/-Nm` | 今天之后 / 之前的 N 个月 |
| `/+Ny`、`/-Ny` | 今天之后 / 之前的 N 年 |

`N` 默认为 1，因此 `/+1d` 与 `/-1m` 与 Foam 一致。输入 `/+3` 会提示全部四种 `/+3*` 变体；`/+3w` 则直接补全。输入 `/` 后候选会立即自动出现。每条命令都会按照与 `:FoamDailyNote` 相同的 `foam_template.filepath` 规则创建或打开相应的每日笔记。若命令独占 Markdown 表格单元格内容（例如 `| /tomorrow |`），也会自动执行并保留表格结构。

设置 `open_daily_note_on_startup = true` 可在 Neovim 启动时自动打开今日笔记，与 Foam 的 `foam.openDailyNote.onStartup` 设置保持一致。

使用 `gx`、`:FoamFollowLink` 或 LSP 定义跳转（`gd`）跟随 `[[Title]]` 通常会打开匹配的笔记。当 `create_missing_note = true`（默认）时，未解析的链接会创建笔记而非仅警告：链接标题会被净化为文件系统安全的名字，优先使用 `new-note` 模板（没有模板文件时回退到内置默认模板），始终补齐 `title`/`date`/`tags` 头信息，并打开新笔记。设置 `create_missing_note = false` 可保留旧行为。

`:FoamInsertLink github`（或 `link_style = "github"`）会插入 `[Title](relative/path.md)`，路径经过 URL 编码且相对于当前笔记。这些链接在 GitHub 上可点击，因此推送后的笔记可在那里跳转到目标。默认的 `wiki` 样式保留 `[[Title]]` 加引用定义。

文件列表、全文搜索、模糊排序与交互式选择器均在内存索引之上用 Lua 实现，因此默认的 `picker_backend = "local"` 不会启动外部进程，也无需下载。设置 `picker_backend = "tools"` 可改用 fd/rg/fzf，或设为 `"auto"` 仅在笔记数超过 `picker_external_threshold`（默认 2000）时切换。当确实需要工具且 `auto_install_tools = true` 时，缺失的二进制会被下载到 `stdpath("data")/foam-aio/bin/<os>-<arch>` 并离线复用。当 `auto_install_tools = false` 时，foam-aio 会改为询问你手动安装、运行 `:FoamInstallTools`，或停止提示（该选择跨会话保留）。下载受 `download_max_bytes` 限制；失败不致命，会回退到 Lua 实现。`link_picker = "unresolved"`（默认）仅在 `[[...]]` 无法被索引解析时打开选择器，`"always"` 每次跟随时都打开，`"off"` 则禁用。`:FoamFind [query]` 使用相同的选择器直接打开任意笔记。

## URL 标题与智能粘贴

`:FoamResolveUrl`（别名 `:FoamUrlTitle`）异步解析 HTTP(S) URL，不会阻塞编辑器。光标所在行有链接或 URL 时会刷新已有 Markdown 链接文本，并将裸 URL、自动链接和占位链接转换为 `[Title](url)`（引用定义会更新或补充带引号的标题）。如果光标所在行没有 URL，则扫描当前缓冲区中的占位链接、缺少标题的引用定义、自动链接与裸 URL。传入 `all`（`:FoamResolveUrl all`）可刷新缓冲区中的所有 URL 链接。结果会在内存中缓存，同一 URL 只发起一次请求。

`:FoamPaste` 读取系统剪贴板（或可选的显式参数），并按内容自动处理：

- **URL**：立即插入 `[url](url)`，随后异步用页面标题替换链接文本。标题依次从 `<title>`、`og:title`/`twitter:title` 或第一个 `<h1>` 提取，支持 HTML 实体解码与常见字符集转换。
- **本地图像/视频/音频/附件文件**：复制到 `assets_dir`（默认相对于工作区根目录的 `assets`），若已在资源目录中则直接使用。图片生成 `![alt](相对路径)`，视频生成 `<video controls src="..."></video>`，音频生成 `<audio controls src="..."></audio>`，其他资源生成 Markdown 链接。每行一个路径的多个文件会全部导入。链接相对于当前笔记并做 URI 编码，预览也能正确解析。
- **剪贴板图片**（截图）：当剪贴板无文本时保存为 PNG 到 `assets_dir`。Windows 使用内置 PowerShell（`System.Windows.Forms.Clipboard`），Linux 使用 `wl-paste` 或 `xclip`，macOS 在可用时使用 `pngpaste`。
- **直接的远程图片/视频/音频 URL**：当 `paste_remote_assets = true` 时异步下载到 `assets_dir`，完成后替换为本地资源标记。
- **其他文本**：原样插入到光标位置。

预览渲染支持带 `controls`、`playsinline`、`preload`、`loop`、`autoplay`、`muted` 与 `poster` 属性的 `<video>`/`<audio>` 原始 HTML 标签，并能正确解析媒体/链接目标中的百分号编码本地路径。

## Markdown 编辑辅助

`markdown_editing = true` 会启用参考常见 Neovim Markdown 插件的编辑能力：

- 在插入模式下，于列表项（`-`、`*`、`+`）、有序列表（`1.`、`1)`）、任务项（`- [ ]`）或引用块（`>`）中按 Enter 会自动续写标记（有序数字递增、任务复选框重置）；在空列表项上按 Enter 会移除标记并退出列表。围栏代码块内不受影响。
- `:FoamToggleCheckbox` 在光标行或可视范围内切换 `[ ]`/`[x]`，并可把普通列表项转换为未勾选任务。
- `:FoamToggleBold`、`:FoamToggleItalic`、`:FoamToggleCode`、`:FoamToggleStrike` 与 `:FoamToggleHighlight` 用对应的行内标记包裹或取消包裹光标下的单词或可视选区。在可视模式下使用 `:FoamToggleBold` 会按选区范围处理，也可以直接映射 `require("foam-aio.edit").toggle_format("bold", { use_visual = true })`。

**冲突防护：** 默认 `avoid_plugin_conflicts = true`。当检测到已知冲突插件或已加载模块——包括 `img-clip.nvim`/`img-clip`、`markdown-paste-image.nvim`、`paste-image.nvim`、`md-img-paste.vim`、`mkdnflow.nvim`、`bullets.vim`、`autolist.vim`、`vim-markdown`、`table-mode` 与 `markdown-toc`——或者目标映射已存在时，会跳过自动编辑键位。键位被跳过时显式的 `:Foam*` 命令仍可使用，由你选择喜欢的实现。若想完全关闭编辑辅助但保留命令，可设置 `markdown_editing = false`。

## 表格编辑

将光标置于带分隔行（`| --- | --- |`）的 Markdown 表格内，使用 `:FoamTable*` 命令插入或删除行列。分隔行不可删除；删除表头会把第一行数据提升为表头。

`:FoamTableSetAlignment [left|center|right|none] [all]` 修改光标所在列的对齐方式。追加 `all` 应用到所有列，或省略对齐方式以交互选择。单元格内转义的管道符（`\|`）会被保留。

## 未使用资源与资源跟踪

运行 `:FoamCleanUnusedAssets` 会扫描工作区内所有 Markdown 笔记对图像、视频、音频、文档及其他已配置附件的引用。它可以识别 `![alt](path)`、`[text](path)`、引用定义、`![[file.png]]` 嵌入、HTML 媒体/链接属性（`src`、`href`、`poster`、`srcset`）、include 指令、自动链接以及 frontmatter 路径值。未被引用的资源文件会被移动到 `<root>/unused-assets`（或 `unused_assets_dir`）；文件会平铺在该目录下，重名时在扩展名前追加 `-1`、`-2` 等后缀。以点开头的目录、`exclude_dirs` 与 `unused-assets` 本身会被跳过。

当 `track_assets_on_save = true` 时，保存笔记还会跟踪其磁盘旧版本中的资源引用。如果某次编辑移除了引用，且工作区内没有其他 Markdown 笔记再引用该资源，文件会被移入 `unused-assets`。这些移动会被标记为待删除：撤销编辑（或重新输入引用）会自动把文件恢复到原路径；退出 Neovim 或切换工作目录时完成待删除清理。`:FoamCleanUnusedAssets` 只归档文件，不会安排自动删除。

## 目录（TOC）

`:FoamTOC`（同时提供 `:FoamGenerateTOC` / `:FoamUpdateTOC`）会在光标位置插入带缩进的 Markdown 列表，链接格式为 `[标题](#anchor)`。标题级别通过两个空格缩进体现，锚点采用 GitHub 风格（保留 Unicode；重复标题追加 `-1`、`-2` 等），frontmatter 与围栏代码块中的标题会被忽略。在已有目录内执行该命令会原地更新目录。

当 `toc_auto_update = true`（默认）时，笔记中任何可识别的目录块（由指向 `#anchor` 的连续列表项组成）都会在标题编辑后（`TextChanged` / 离开插入模式）以及保存前自动重建。`toc_min_level` 与 `toc_max_level` 用于限制包含的标题级别。

## 引用定义

当 `link_definitions` 为 `"withExtensions"` 或 `"withoutExtensions"`（对应 Foam 的 `foam.edit.linkReferenceDefinitions`）时，保存笔记会自动重建其 wiki 链接的引用定义，并始终放在文件最后一块。生成的目标路径相对于当前笔记，保留 `#Heading` 等片段，已有受管理定义的标题会被保留；手写的外部链接、脚注与 Markdown 引用式链接定义不会被改动。设为 `"none"` 会移除为 wiki 链接生成的定义，设为 `"off"` 则关闭此保存钩子。

## 格式化

当 `format_on_save = true`（默认）时，Markdown 缓冲区会在 `BufWritePre` 时被格式化。运行 `:FoamFormat` 可在不保存的情况下格式化，或使用 `:FoamFormatToggle off` / `:FoamFormatToggle on` 在运行时控制保存钩子。不带参数执行 `:FoamFormatToggle` 会翻转当前值。

内置格式化器以 Lua 实现，且不会改动围栏代码块。可在 `format` 中单独禁用规则：

- `trim_trailing_whitespace` — 移除行尾空格；`preserve_hard_breaks` 保留 Markdown 的两空格换行。
- `ensure_final_newline` — 保证结尾换行。
- `normalize_headings` — 折叠 `#` 之后多余的空格，并把 `#Title` 规范化为 `# Title`。
- `max_blank_lines` — 折叠过长的连续空行（设为 `0` 可禁用）。
- `normalize_table_pipes` — 可选；为表格行添加前导/尾随管道符，并对齐列宽（补齐过窄、缩减过宽的单元格）。

## 实时预览

运行 `:FoamPreview` 可在默认浏览器中渲染当前 Markdown 缓冲区，并在输入时持续刷新。Foam 会启动一个小型本地 HTTP 服务器（仅回环地址），打开页面，并在 `TextChanged`、`TextChangedI` 与 `BufWritePost` 时推送更新。

渲染器为内置实现，因此无需外部 Markdown 工具。它覆盖标题、围栏代码、行内代码、粗体/斜体/删除线、引用、列表、表格、链接、自动链接、图片与 wiki 链接（通过索引解析，未解析链接会被高亮），以及下面的扩展。

```lua
require("foam-aio").setup({
  preview_host = "127.0.0.1",
  preview_port = 0, -- 0 表示自动挑选端口
  preview_refresh_ms = 400, -- 页面轮询变化的频率
})
```

### 预览样式

预览内置主题：`auto`（跟随系统配色）、`github`、`github-dark`、`academic`、`minimal` 与 `newspaper`。所有样式都由 CSS 变量驱动，因此自定义 CSS 可覆盖局部（例如 `--foam-font`、`--foam-width` 或 `--foam-link`）。

点击预览右下角的 **Style** 按钮可打开样式面板。它显示当前主题与自定义 CSS，可即时切换主题，并提供：

- **Apply** — 将所选主题与 CSS 应用到当前页面，不保存。
- **Save** — 把主题与 CSS 写入 `preview_style_file`（默认 `.foam/preview.css`），使其在下一次预览启动后仍然生效。
- **Reset** — 清空 CSS 并把主题恢复为 `auto`（按下 Save 前不会保存）。

设置 `preview_style_file = false` 可仅允许内存内编辑。当不存在已保存的样式文件时，`preview_theme` 与 `preview_custom_css` 提供初始值。

### 扩展预览语法

- **数学公式**：`$E=mc^2$` 用于行内公式，`$$...$$` 用于显示公式（单行或用 `$$` 行围起）。使用 KaTeX 渲染。
- **图表**：```` ```mermaid ```` 围栏渲染 Mermaid 图表。
- **图表**：```` ```chart ```` 围栏接收 Chart.js JSON 配置并渲染为 canvas 图表。
- **幻灯片**：在 frontmatter 中添加 `foam_slides: true`；每个 `---` 水平线开启新的 reveal.js 幻灯片。
- **代码**：围栏信息字符串支持语言（`` ```lua ``）、`numbers` / `nonumbers`、`{2,4-6}` 行高亮，以及运行标记（默认 `run`）。按语言高亮使用内置离线分词器；行内 `` `code` `` 使用快速语言猜测并回退为纯文本。标记为 `run` 的 JavaScript 块在浏览器中执行；其他语言复制到剪贴板。可用 `preview_code_run_marker` 修改标记。
- **媒体**：`![clip](media/clip.mp3)` 与常见的音视频扩展渲染为 `<audio>` / `<video>` 播放器。相对路径由预览服务器从工作区根目录提供。
- **包含**：`<!-- include: notes/part.md -->` 在渲染前插入另一个文件。路径相对于包含文件，递归深度受 `preview_include_max_depth` 限制，工作区之外的路径会被拒绝。
- **任务列表**：`- [ ]` 与 `- [x]` 渲染为禁用的复选框。
- **Emoji**：GitHub 风格短代码，如 `:smile:`、`:heart:`、`:+1:`，渲染为 emoji。
- **上标/下标与高亮**：`x^2^`、`H~2~O`、`==important==` 与 `<mark>important</mark>` 渲染为 `<sup>`、`<sub>` 与 `<mark>`。
- **GitHub HTML**：白名单原始标签，如 `<details><summary>More</summary>...</details>`、`<kbd>`、`<sub>`、`<sup>` 与简单表格会渲染为 HTML；不安全标签与属性会被转义或丢弃。
- **脚注**：`[^1]` 引用与 `[^1]: note text` 定义会被收集到带返回链接的编号脚注区。
- **缩写**：`*[HTML]: Hyper Text Markup Language` 使之后出现的 `HTML` 在悬停时显示定义。
- **告警**：引用形式的 `> [!NOTE]`、`[!TIP]`、`[!IMPORTANT]`、`[!WARNING]`、`[!CAUTION]` 渲染为彩色标注框。
- **定义列表**：术语行后接 `: 定义` 行，渲染为 `<dl>`。
- **链接与图片**：裸 URL 变为链接，`![alt](src "title")` 设置图片标题。

KaTeX、Mermaid、Chart.js 与 reveal.js 首次下载到 foam-aio 缓存后由本地预览服务器提供，因此首次成功下载后预览可完全离线使用。设置 `preview_offline_assets = false` 可继续使用 CDN URL，或设置 `preview_enhanced = false` 完全跳过这些库（公式、图表与图表 JSON 仍以文本可读形式保留）。运行 `:FoamDownloadAssets` 或 `:FoamUpdateTools assets` 可刷新它们。`require("foam-aio.preview").render(md, { base_dir = ... })` 返回渲染后的 HTML 与幻灯片标记，而无需启动服务器。

使用 `:FoamPreviewStop` 停止预览。Neovim 退出时服务器会自动关闭。

## 诊断

当 `diagnostics = true`（默认）时，Foam 通过 `vim.diagnostic` 发布未解析的 wiki 链接与缺失的引用定义目标，使它们与 LSP 诊断表现一致（虚拟文本、符号、`:lua vim.diagnostic.setloclist()`）。诊断会在 `BufEnter`、`BufReadPost` 与 `BufWritePost` 时刷新。

使用 `:FoamCheckLinks` 可将相同问题收集到 quickfix 列表中。

## 模板变量

模板 frontmatter 与 Foam 保持兼容：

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

支持的占位符包括：

- `$FOAM_TITLE`
- `$FOAM_DATE_YEAR`、`$FOAM_DATE_YEAR_SHORT`
- `$FOAM_DATE_MONTH`、`$FOAM_DATE_DATE`
- `$FOAM_DATE_DAY_NAME`、`$FOAM_DATE_DAY_NAME_SHORT`
- `$FOAM_DATE_MONTH_NAME`、`$FOAM_DATE_MONTH_NAME_SHORT`
- `$FOAM_DATE_ISO` — `YYYY-MM-DD`
- `$FOAM_DATE_FORMATTED`、`$FOAM_TIME`、`$FOAM_DATETIME` — 按地区/区域格式化
- `${CURRENT_YEAR}`、`${CURRENT_MONTH}`、`${CURRENT_DATE}`
- `${CURRENT_DAY_NAME}`、`${CURRENT_DAY_NAME_SHORT}`
- `${CURRENT_DATE_FORMATTED}`、`${CURRENT_TIME}`、`${CURRENT_DATETIME}`
- `$CURRENT_YEAR`、`$CURRENT_MONTH`、`$CURRENT_DATE`
- `$CURRENT_DAY_NAME`、`$CURRENT_DAY_NAME_SHORT`
- `$CURRENT_DATE_FORMATTED`、`$CURRENT_TIME`、`$CURRENT_DATETIME`

### 地区与日期格式

默认情况下，星期/月份名称以及 `%x` / `%X` / `%c` 使用系统地区，因此生成的名称与运行 Neovim 的机器一致。你可以全局覆盖地区，或在模板、当前笔记的 frontmatter 中覆盖：

```lua
require("foam-aio").setup({
  region = {
    locale = "de_DE.UTF-8",
    date_format = "%d.%m.%Y",
    time_format = "%H:%M",
    datetime_format = "%c",
    timezone = "+01:00",
    week_start = 1, -- 1 = 周一，7 = 周日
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

frontmatter 键会覆盖全局 `region` 表；模板 frontmatter 覆盖全局设置，当前缓冲区的 frontmatter 覆盖模板。`foam_locale`、`foam_date_format`、`foam_time_format`、`foam_datetime_format`、`foam_timezone` 与 `foam_week_start` 作为别名同样被接受。地区会在日期格式化期间临时应用并立即恢复，因此其他插件保持其地区设置不变。

`timezone` 接受系统默认值（`Z`、`UTC`）、固定偏移（如 `+08:00` 或 `-0500`），或留空使用系统时区。`week_start` 影响相对星期片段，如 `/monday`。

## 工具与更新

大多数工具逻辑为基于内存索引的纯 Lua。外部二进制是可选加速器，仅在配置后才会下载并本地缓存。下载任何东西之前，插件会先复用系统已安装的兼容命令：

| 工具 | 用途 | 本地实现 | 系统回退 |
| --- | --- | --- | --- |
| `fd` / `fdfind` | 快速列出笔记文件 | 基于索引的 `list_files` | `find`（仅 Unix） |
| `rg` | 笔记全文搜索 | 基于索引的 `search_files` | `grep` |
| `fzf` | 候选排序与交互式选择器 | Lua 模糊排序 + 原生浮动选择器 | — |

解析顺序为：显式的 `tool_paths` 条目，然后是已缓存的二进制，最后是系统命令（及其回退）。回退仅使用可移植参数（`grep -rIl -i -F`，结果在 Lua 中按扩展名过滤；`find -type f -iname …`），任何失败都会回退到 Lua 实现，因此较旧或非 GNU 工具依然可用。在 Windows 上，`find.exe` 会被拒绝，因为它搜索文件内容而非列出文件；mingw/Git Bash 自带的真正 GNU `find` 会通过 `--version` 检测并使用。

- `:FoamInstallTools [name]` 在不存在兼容命令时下载缺失工具（或全部三个）。
- `:FoamUpdateTools [all|tools|assets]` 查询 GitHub Releases API 获取最新标签，强制刷新缓存二进制，并刷新预览资源。默认为 `all`；使用 `tools` 或 `assets` 处理单组。
- `:FoamToolsStatus` 打印解析出的路径（或系统回退）与版本。
- `:FoamDownloadAssets` 缓存预览库而不动 CLI 工具。

下载使用 `curl`（或 Windows 上的 `wget` / PowerShell）、`tar` 与 PowerShell `Expand-Archive`（可用时），并跳过大于 `download_max_bytes` 的文件。版本记录在缓存二进制旁的 `.versions.json` 中。每个缓存文件都无需网络即可复用，因此更新是唯一需要联网的操作。

### 自定义路径与来源

如果网络较慢或不可用，你可以让插件指向已有的工具，或指向你在别处准备好的压缩包：

```lua
require("foam-aio").setup({
  picker_backend = "tools",
  tool_paths = {
    fd = "/opt/bin/fd",              -- 直接使用，不下载
    rg = "C:/tools/rg.exe",
  },
  tool_sources = {
    fzf = "D:/offline/fzf-0.56.3-windows_amd64.zip", -- 本地压缩包
    -- 或任意镜像："https://mirror.example/fzf.tar.gz"
  },
  asset_sources = {
    ["katex.js"] = "D:/offline/katex.min.js",
  },
  tools_dir = "D:/foam-cache", -- 下载二进制安装位置
})
```

- `tool_paths` 优先于缓存与 `PATH`。把键指向已有可执行文件即可完全跳过下载。
- `tool_sources` / `asset_sources` 接受完整 URL、`file://` URL 或纯本地路径（含 `~/`）。本地压缩包会被复制并解压；本身即为可执行文件的本地来源（`fd`、`rg.exe`、`fzf`）会被直接复制到缓存。
- `:FoamInstallTools` / `:FoamUpdateTools` 同样使用这些来源，因此无法联网的机器也能从 U 盘或内网镜像进行部署。
- 使用 `:FoamToolsStatus` 检查每个工具解析到了哪个路径与来源。

## 兼容性说明

- 所有命令保持 `:Foam*` 前缀；插件/模块名为 `foam-aio`。
- 插件不会改写 `.foam` 目录名、`foam_template` frontmatter 键或笔记中的 `$FOAM_*` 占位符名称。
- 生成的图谱是采用简单圆形布局的静态 HTML 页面，并非交互式 Foam 图谱面板。
- `.vscode/extensions.json` 中的其他 VS Code 扩展（如 Prettier 与 todo-tree 高亮）不在本插件范围内。基础 Markdown 表格编辑由 `:FoamTable*` 命令覆盖。
- 索引在内存中构建并在写入后刷新。若文件在 Neovim 之外发生变化，请使用 `:FoamRefresh`。
