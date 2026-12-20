-- Small self-contained syntax highlighter used by the preview. It emits
-- `<span class="tok-*">` markup so no JavaScript library or network request
-- is needed: highlighted pages work fully offline on every platform.

local M = {}

local function escape(s)
  return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local aliases = {
  js = "javascript", jsx = "javascript", mjs = "javascript", cjs = "javascript", node = "javascript",
  ts = "typescript", tsx = "typescript",
  py = "python", py3 = "python",
  sh = "bash", shell = "bash", zsh = "bash", console = "bash", terminal = "bash",
  yml = "yaml", htm = "html", xml = "xml", svg = "xml", xhtml = "html",
  cxx = "cpp", cc = "cpp", ["c++"] = "cpp", h = "c", hpp = "cpp",
  cs = "csharp", ["c#"] = "csharp", rs = "rust", rb = "ruby",
  scss = "css", less = "css", jsonc = "json", json5 = "json",
  dockerfile = "dockerfile", tex = "latex", viml = "vim", vimscript = "vim",
  md = "markdown", text = "plain", txt = "plain", plain = "plain",
}

local keywords = {
  javascript = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield true false null undefined get set",
  typescript = "async await break case catch class const continue declare default delete do else enum export extends finally for from function if implements import in instanceof interface let new of private protected public readonly return static super switch this throw try type typeof var void while yield true false null undefined",
  python = "and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield match case",
  lua = "and break do else elseif end false for function goto if in local nil not or repeat require return then true until while",
  bash = "if then else elif fi for while until do done case esac function in return export local declare source alias unset readonly set trap exit shift echo printf",
  json = "true false null",
  yaml = "true false null yes no on off",
  toml = "true false",
  sql = "select from where insert into update set delete create table drop alter index join left right inner outer on group by order having limit offset distinct as and or not null is in like between union all values primary key foreign references default",
  go = "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil",
  rust = "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
  java = "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while true false null",
  cpp = "alignas auto bool break case catch char class const constexpr continue default delete do double else enum explicit export extern false float for friend if inline int long mutable namespace new noexcept nullptr operator private protected public register return short signed sizeof static struct switch template this throw true try typedef typename union unsigned using virtual void volatile while",
  c = "auto break case char const continue default do double else enum extern float for goto if int long register return short signed sizeof static struct switch typedef union unsigned void volatile while",
  csharp = "abstract as base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach get if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sbyte sealed set short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using value var virtual void volatile while",
  php = "abstract and array as break case catch class clone const continue declare default die do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile extends final finally for foreach function global if implements include include_once instanceof insteadof interface isset list namespace new null or print private protected public require require_once return static switch throw trait true false try unset use var while xor yield",
  ruby = "alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue return self super then true undef unless until when while yield",
  css = "important",
  vim = "function endfunction if else elseif endif for endfor while endwhile let set call return echo autocmd augroup command map nmap imap vmap inoremap nnoremap local let const abort",
  latex = "begin end document section subsection package usepackage",
  markdown = "",
  plain = "",
}

local builtins = {
  javascript = "console document window Math JSON Array Object String Number Boolean Promise Promise Date RegExp Error Map Set Symbol setTimeout setInterval clearTimeout clearInterval fetch require module exports process",
  typescript = "console document window Math JSON Array Object String Number Boolean Promise Date Map Set Record Partial Readonly Omit Pick",
  python = "print len range dict list set tuple str int float bool open enumerate zip map filter sum min max abs sorted isinstance super self",
  lua = "print pairs ipairs next tostring tonumber type pcall xpcall error assert table string math vim",
  bash = "cd pwd ls cat grep sed awk find cp mv rm mkdir touch chmod source",
  php = "array_key_exists count strlen sprintf json_encode json_decode",
  ruby = "puts p attr_accessor attr_reader require",
}

local profiles = {}

local function define(name, opts)
  opts = opts or {}
  opts.keywords = opts.keywords or keywords[name] or ""
  opts.builtins = opts.builtins or builtins[name] or ""
  opts.line_comments = opts.line_comments or {}
  opts.strings = opts.strings or { '"', "'", "`" }
  opts.word_chars = opts.word_chars or "[%w_]"
  profiles[name] = opts
end

define("javascript", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("typescript", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("python", { line_comments = { "#" }, strings = { '"', "'" } })
define("lua", { line_comments = { "--" }, block_comment = { "--[[", "]]" }, strings = { '"', "'" } })
define("bash", { line_comments = { "#" }, strings = { '"', "'" } })
define("json", {})
define("yaml", { line_comments = { "#" }, strings = { '"', "'" } })
define("toml", { line_comments = { "#" }, strings = { '"', "'" } })
define("ini", { line_comments = { "#", ";" }, strings = { '"', "'" } })
define("sql", { line_comments = { "--" }, block_comment = { "/*", "*/" } })
define("go", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("rust", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("java", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("cpp", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("c", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("csharp", { line_comments = { "//" }, block_comment = { "/*", "*/" } })
define("php", { line_comments = { "//", "#" }, block_comment = { "/*", "*/" } })
define("ruby", { line_comments = { "#" }, strings = { '"', "'" } })
define("css", { block_comment = { "/*", "*/" } })
define("html", { tag_mode = true, block_comment = { "<!--", "-->" } })
define("xml", { tag_mode = true, block_comment = { "<!--", "-->" } })
define("vim", { line_comments = { '"' }, strings = { '"', "'" } })
define("diff", { line_comments = {} })
define("latex", { line_comments = { "%" } })
define("dockerfile", { line_comments = { "#" } })
define("markdown", {})
define("plain", { keywords = "", builtins = "", line_comments = {}, strings = {} })

local function word_set(text)
  local set = {}
  for word in tostring(text or ""):gmatch("%S+") do
    set[word] = true
  end
  return set
end

local function profile_for(lang)
  local name = tostring(lang or ""):lower():match("^([%w%+#-]+)")
  name = aliases[name] or name or "generic"
  local prof = profiles[name]
  if prof then
    return prof, name
  end
  -- Unknown languages still get strings, numbers and comments highlighted.
  local generic = {
    keywords = keywords[name] or "", builtins = "", line_comments = { "#", "//", "--" },
    block_comment = { "/*", "*/" }, strings = { '"', "'", "`" },
  }
  generic._keywords = word_set(generic.keywords)
  generic._builtins = word_set(generic.builtins)
  return generic, name
end

for _, prof in pairs(profiles) do
  prof._keywords = word_set(prof.keywords)
  prof._builtins = word_set(prof.builtins)
end

local function starts_with(line, i, prefix)
  return line:sub(i, i + #prefix - 1) == prefix
end

local function scan_string(line, i, quote)
  local j = i + 1
  local escaped = false
  while j <= #line do
    local c = line:sub(j, j)
    if escaped then
      escaped = false
    elseif c == "\\" then
      escaped = true
    elseif c == quote then
      return j
    end
    j = j + 1
  end
  return #line
end

local function tag_tokens(line, i)
  -- Return the end index of an HTML/XML tag and tokens for its contents.
  local finish = line:find(">", i + 1, true) or #line
  local name_start = i + 1
  if line:sub(name_start, name_start) == "/" then
    name_start = name_start + 1
  end
  local name = line:sub(name_start, finish):match("^[%w:._-]+")
  if not name then
    return finish, { { "tag", line:sub(i, finish) } }
  end

  local tokens = { { "tag", line:sub(i, name_start + #name - 1) } }
  local pos = name_start + #name
  while pos <= finish do
    local s, e, attr = line:find("([%w:._-]+)%s*=", pos)
    if not s or s > finish then
      break
    end
    if s > pos then
      tokens[#tokens + 1] = { "plain", line:sub(pos, s - 1) }
    end
    tokens[#tokens + 1] = { "attr", attr }
    pos = e + 1
    local qstart = line:find("[\"']", pos)
    if qstart and qstart <= finish then
      local quote = line:sub(qstart, qstart)
      local qend = line:find(quote, qstart + 1, true) or finish
      if qstart > pos then
        tokens[#tokens + 1] = { "plain", line:sub(pos, qstart - 1) }
      end
      tokens[#tokens + 1] = { "string", line:sub(qstart, qend) }
      pos = qend + 1
    end
  end
  if pos <= finish then
    tokens[#tokens + 1] = { "plain", line:sub(pos, finish) }
  end
  return finish, tokens
end

local function highlight_line(line, state, prof)
  local out = {}
  local i = 1

  local function push(class, text)
    if text ~= "" then
      out[#out + 1] = { class, text }
    end
  end

  if state.block_comment then
    local close_start, close_end = line:find(prof.block_comment[2], i, true)
    if close_start then
      push("comment", line:sub(i, close_end))
      i = close_end + 1
      state.block_comment = nil
    else
      push("comment", line:sub(i))
      return out
    end
  end

  while i <= #line do
    local c = line:sub(i, i)
    local rest = line:sub(i)
    local comment_match = nil
    for _, prefix in ipairs(prof.line_comments) do
      if starts_with(line, i, prefix) then
        comment_match = prefix
        break
      end
    end

    if prof.block_comment and starts_with(rest, 1, prof.block_comment[1]) then
      local close_start, close_end = line:find(prof.block_comment[2], i + #prof.block_comment[1], true)
      if close_start then
        push("comment", line:sub(i, close_end))
        i = close_end + 1
      else
        push("comment", line:sub(i))
        state.block_comment = true
        break
      end
    elseif prof.tag_mode and c == "<" and line:sub(i + 1, i + 1):match("[%w!/]") then
      local finish, tokens = tag_tokens(line, i)
      for _, token in ipairs(tokens) do
        push(token[1], token[2])
      end
      i = finish + 1
    elseif comment_match then
      push("comment", line:sub(i))
      break
    elseif vim.tbl_contains(prof.strings, c) then
      local finish = scan_string(line, i, c)
      local text = line:sub(i, finish)
      local after = line:sub(finish + 1):match("^%s*(:)")
      push(after and "property" or "string", text)
      i = finish + 1
    elseif c:match("%d") and (i == 1 or not line:sub(i - 1, i - 1):match("[%w_]")) then
      local number = line:sub(i):match("^0[xX][%da-fA-F]+%.?[%da-fA-F]*")
        or line:sub(i):match("^%d+%.?%d*[eE]?[+-]?%d*")
      number = number or c
      push("number", number)
      i = i + #number
    elseif c:match("[%a_]") then
      local word = line:sub(i):match("^[%w_]+") or c
      local class = "plain"
      if prof._keywords[word] then
        class = "keyword"
      elseif prof._builtins[word] then
        class = "builtin"
      elseif line:sub(i + #word, i + #word) == "(" then
        class = "function"
      end
      push(class, word)
      i = i + #word
    elseif c:match("%s") then
      local spaces = line:sub(i):match("^%s+") or c
      push("plain", spaces)
      i = i + #spaces
    else
      push("operator", c)
      i = i + 1
    end
  end

  return out
end

local function render_tokens(tokens)
  local out = {}
  for _, token in ipairs(tokens) do
    if token[1] == "plain" then
      out[#out + 1] = escape(token[2])
    else
      out[#out + 1] = '<span class="tok-' .. token[1] .. '">' .. escape(token[2]) .. "</span>"
    end
  end
  return table.concat(out)
end

-- Plain find-loop splitter: same result as vim.split(text, "\n", { plain = true })
-- but without the intermediate capture tables, which reduces GC on large files.
local function split_lines(s)
  local out = {}
  local start = 1
  while true do
    local pos = s:find("\n", start, true)
    if not pos then
      out[#out + 1] = s:sub(start)
      return out
    end
    out[#out + 1] = s:sub(start, pos - 1)
    start = pos + 1
  end
end

-- Highlight each source line separately while keeping block-comment state.
function M.lines(code, lang)
  local prof, name = profile_for(lang)
  local source = split_lines(tostring(code or ""))
  local state = {}
  local out = {}
  for _, line in ipairs(source) do
    if name == "plain" then
      out[#out + 1] = escape(line)
    else
      out[#out + 1] = render_tokens(highlight_line(line, state, prof))
    end
  end
  return out
end

-- Guess a language for inline code. Returns nil when highlighting would add
-- nothing useful, in which case callers fall back to escaped plain text.
function M.guess(code)
  local text = tostring(code or "")
  if text:match("^%s*[{[]") and text:find(":") then
    return "json"
  end
  if text:match("^%s*</?[%w-]+%s*") and text:find(">") then
    return "html"
  end
  local function any(patterns)
    for _, pattern in ipairs(patterns) do
      if text:match(pattern) then
        return true
      end
    end
    return false
  end
  if any({ "^%s*select%s+", "%s+from%s+" }) then
    return "sql"
  end
  if any({ "function%s", "%s=>%s", "^%s*const%s", "^%s*let%s", "^%s*var%s", "%.%w+%(" }) then
    return "javascript"
  end
  if any({ "^%s*def%s", "^%s*class%s", "^%s*import%s", "^%s*from%s", "^%s*print%(" }) then
    return "python"
  end
  if any({ "^%s*local%s", "^%s*require%(" }) then
    return "lua"
  end
  if any({ "^%s*[$]%s*%w", "^%s*echo%s", "^%s*cd%s", "^%s*grep%s", "^%s*sudo%s" }) then
    return "bash"
  end
  return "generic"
end

function M.inline(code)
  local text = tostring(code or "")
  local prof = profile_for(M.guess(text))
  local tokens = highlight_line(text, {}, prof, "generic")
  local useful = false
  for _, token in ipairs(tokens) do
    if token[1] ~= "plain" then
      useful = true
      break
    end
  end
  if not useful then
    return nil
  end
  return render_tokens(tokens)
end

return M
