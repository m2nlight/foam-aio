local util = require("foam-aio.util")
local config = require("foam-aio.config")
local index = require("foam-aio.index")

local M = {}

local function open_external(path)
  util.open_url(path)
end

function M.build_html(index_data)
  local nodes = {}
  local edges = {}
  local node_index = {}

  for i, entry in ipairs(index_data.entries) do
    node_index[index.key(entry.path)] = i - 1
    table.insert(nodes, {
      label = entry.title or entry.stem,
      path = entry.rel,
      tags = entry.tags,
    })
  end

  for _, edge in ipairs(index_data.edges) do
    local from = node_index[index.key(edge.from.path)]
    local to = node_index[index.key(edge.to.path)]
    if from and to and from ~= to then
      table.insert(edges, { s = from, t = to })
    end
  end

  local json = vim.json.encode({ nodes = nodes, edges = edges }):gsub("</", "<\\/")
  local safe_json = json:gsub("%%", "%%%%")

  local html = table.concat({
    "<!doctype html>",
    '<meta charset="utf-8">',
    "<title>Foam Graph</title>",
    '<style>html,body{margin:0;height:100%;background:#111;color:#eee;font-family:sans-serif}svg{width:100%;height:100%}</style>',
    '<svg id="g"></svg>',
    "<script>",
    "const data=__DATA__;",
    'const svg=document.getElementById("g");',
    "const w=window.innerWidth,h=window.innerHeight;",
    'svg.setAttribute("viewBox","0 0 "+w+" "+h);',
    "const n=Math.max(data.nodes.length,1);",
    "const cx=w/2,cy=h/2,r=Math.min(w,h)*0.36;",
    "data.nodes.forEach((d,i)=>{const a=(i/n)*Math.PI*2;d.x=cx+Math.cos(a)*r;d.y=cy+Math.sin(a)*r;});",
    'const ns="http://www.w3.org/2000/svg";',
    "const mk=(t,a)=>{const e=document.createElementNS(ns,t);for(const k in a)e.setAttribute(k,a[k]);return e;};",
    'data.edges.forEach(e=>{const a=data.nodes[e.s],b=data.nodes[e.t];if(!a||!b)return;svg.appendChild(mk("line",{x1:a.x,y1:a.y,x2:b.x,y2:b.y,stroke:"#4f6","stroke-opacity":0.45}));});',
    'data.nodes.forEach(d=>{svg.appendChild(mk("circle",{cx:d.x,cy:d.y,r:6,fill:"#8af"}));const t=mk("text",{x:d.x+9,y:d.y+4,fill:"#eee","font-size":"12"});t.textContent=d.label;const title=mk("title",{});title.textContent=d.path+"\\nTags: "+(d.tags||[]).join(", ");t.appendChild(title);svg.appendChild(t);});',
    "</script>",
  }, "\n")

  return html:gsub("__DATA__", safe_json)
end

function M.open()
  local idx = index.build(true)
  local graph_file = config.get().graph_file or ".foam/graph.html"
  local path = util.join(idx.root, graph_file:gsub("^/+", ""))
  local html = M.build_html(idx)
  util.write_file(path, html)
  util.notify("Graph written to " .. util.relpath(path, idx.root), "INFO")
  open_external(path)
  return path
end

return M
