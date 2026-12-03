#!/usr/bin/env lua5.4

local VERSION = "0.1.0"

local function env_list(name, default)
  local value = os.getenv(name)
  if not value or value == "" then
    return default
  end
  local out = {}
  for item in value:gmatch("[^:]+") do
    out[#out + 1] = item
  end
  return out
end

local INFO = os.getenv("WHY_DPKG_INFO") or "/var/lib/dpkg/info"
local UNIT_DIRS = env_list("WHY_UNIT_DIRS", { "/usr/lib/systemd/system", "/lib/systemd/system", "/etc/systemd/system" })
local TMPFILES_DIRS = env_list("WHY_TMPFILES_DIRS", { "/usr/lib/tmpfiles.d", "/etc/tmpfiles.d", "/run/tmpfiles.d" })
local SCRIPT_INCLUDES = { "*.preinst", "*.postinst", "*.prerm", "*.postrm", "*.config" }
local SCRIPT_KINDS = { preinst = true, postinst = true, prerm = true, postrm = true, config = true }
local MERGED = { "bin", "sbin", "lib", "lib32", "lib64", "libx32" }
local ORDER = { owned = 1, referenced = 2, inferred = 3 }
local MAX_SCRIPT_HITS = 3
local MAX_LIST_OWNERS = 5

local USAGE = [[
usage: why [--json] QUERY...
       why --help | --version

queries:
  PATH         who owns, creates, or references this path
  :PORT        not implemented yet
  user:NAME    not implemented yet

options:
  --json       machine-readable output
  -h, --help   show this help
  --version    show version

exit status: 0 evidence found for every query, 1 at least one query
without evidence, 2 usage error or unsupported query kind
]]

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function run(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then
    return ""
  end
  local out = p:read("a") or ""
  p:close()
  return out
end

local function lines(s)
  return s:gmatch("[^\n]+")
end

local function trim(s)
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  if #s > 100 then
    s = s:sub(1, 97) .. "..."
  end
  return s
end

local function readlink_f(path)
  return (run("readlink -f " .. quote(path)):gsub("\n$", ""))
end

local function exists(path)
  return os.execute("test -e " .. quote(path) .. " || test -L " .. quote(path)) == true
end

local function normalize(path)
  if path:sub(1, 1) ~= "/" then
    local cwd = (run("pwd"):gsub("\n$", ""))
    path = cwd .. "/" .. path
  end
  local parts = {}
  for seg in path:gmatch("[^/]+") do
    if seg == ".." then
      parts[#parts] = nil
    elseif seg ~= "." then
      parts[#parts + 1] = seg
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function variants(path)
  local seen, out = {}, {}
  local function add(p)
    if not seen[p] then
      seen[p] = true
      out[#out + 1] = p
    end
  end
  add(path)
  for _, d in ipairs(MERGED) do
    local top, usr = "/" .. d, "/usr/" .. d
    if path == top or path:sub(1, #top + 1) == top .. "/" then
      add("/usr" .. path)
    elseif path == usr or path:sub(1, #usr + 1) == usr .. "/" then
      add(path:sub(5))
    end
  end
  return out
end

local function find_owners(paths, suffix)
  if #paths == 0 then
    return {}
  end
  local cmd = "grep -rHxF --include=" .. quote("*." .. suffix)
  for _, p in ipairs(paths) do
    cmd = cmd .. " -e " .. quote(p)
    if suffix == "conffiles" then
      cmd = cmd .. " -e " .. quote(p .. " obsolete")
    end
  end
  cmd = cmd .. " -- " .. quote(INFO)
  local hits = {}
  for l in lines(run(cmd)) do
    local file, line = l:match("^(.-%." .. suffix .. "):(.*)$")
    if file then
      local pkg = file:match("([^/]+)%." .. suffix .. "$")
      local path, n = line:gsub(" obsolete$", "")
      hits[#hits + 1] = { pkg = pkg, path = path, obsolete = n > 0 }
    end
  end
  return hits
end

local function existing_dirs(dirs)
  local seen, out = {}, {}
  for _, d in ipairs(dirs) do
    local r = readlink_f(d)
    if r ~= "" and exists(r) and not seen[r] then
      seen[r] = true
      out[#out + 1] = r
    end
  end
  return out
end

local function grep(needles, dirs, includes)
  if #dirs == 0 or #needles == 0 then
    return {}
  end
  local cmd = "grep -rnIF"
  for _, inc in ipairs(includes or {}) do
    cmd = cmd .. " --include=" .. quote(inc)
  end
  for _, n in ipairs(needles) do
    cmd = cmd .. " -e " .. quote(n)
  end
  cmd = cmd .. " --"
  for _, d in ipairs(dirs) do
    cmd = cmd .. " " .. quote(d)
  end
  local res = {}
  for l in lines(run(cmd)) do
    local file, no, text = l:match("^(.-):(%d+):(.*)$")
    if file then
      res[#res + 1] = { file = file, no = no, text = text }
    end
  end
  return res
end

local function bad_after(after, after2)
  if after:match("[%w_%-]") then
    return true
  end
  if after == "." and after2:match("[%w_%-]") then
    return true
  end
  if after == "/" and after2:match("[%w_%-%.]") then
    return true
  end
  return false
end

local function bounded(text, target)
  local init = 1
  while true do
    local s, e = text:find(target, init, true)
    if not s then
      return false
    end
    local before = s > 1 and text:sub(s - 1, s - 1) or ""
    local after, after2 = text:sub(e + 1, e + 1), text:sub(e + 2, e + 2)
    if not before:match("[%w_%-%.]") and not bad_after(after, after2) then
      return true
    end
    init = s + 1
  end
end

local function find_refs(targets, dirs, includes)
  local out = {}
  for _, h in ipairs(grep(targets, dirs, includes)) do
    for _, t in ipairs(targets) do
      if bounded(h.text, t) then
        h.target = t
        out[#out + 1] = h
        break
      end
    end
  end
  return out
end

local function alternatives_info(path)
  local name = path:match("^/etc/alternatives/([^/]+)$")
  if not name then
    local target = (run("readlink " .. quote(path)):gsub("\n$", ""))
    name = target:match("^/etc/alternatives/([^/]+)$")
  end
  if not name then
    return nil
  end
  local q = run("update-alternatives --query " .. quote(name))
  local value = q:match("\nValue: ([^\n]+)")
  local status = q:match("\nStatus: ([^\n]+)")
  if not value then
    return name .. " (no query result)"
  end
  return name .. " -> " .. value .. " (" .. (status or "unknown") .. ")"
end

local function query_path(raw)
  local path = normalize(raw)
  local targets, origin = {}, {}
  local function addtarget(p, via)
    for _, v in ipairs(variants(p)) do
      if not origin[v] then
        origin[v] = via
        targets[#targets + 1] = v
      end
    end
  end
  addtarget(path, "path")
  local resolved = readlink_f(path)
  if resolved ~= "" then
    addtarget(resolved, "target")
  end
  local function tag(src, via)
    return via == "target" and (src .. " (target)") or src
  end

  local ev = {}
  local function add(conf, pkg, source, detail)
    ev[#ev + 1] = { conf = conf, pkg = pkg, source = source, detail = detail, idx = #ev + 1 }
  end

  local owners = find_owners(targets, "list")
  if #owners > MAX_LIST_OWNERS then
    add("owned", "(many)", "file list", #owners .. " packages list this path")
  else
    for _, h in ipairs(owners) do
      add("owned", h.pkg, tag("file list", origin[h.path]), h.path)
    end
  end
  for _, h in ipairs(find_owners(targets, "conffiles")) do
    add("owned", h.pkg, tag("conffile", origin[h.path]), h.path .. (h.obsolete and " (obsolete)" or ""))
  end

  for l in lines(run("dpkg-divert --list")) do
    local from, to, by = l:match("diversion of (.-) to (.-) by (.+)$")
    if from and (origin[from] or origin[to]) then
      add("owned", by, "diversion", from .. " -> " .. to)
    end
  end

  local counts = {}
  for _, h in ipairs(find_refs(targets, { INFO }, SCRIPT_INCLUDES)) do
    local pkg, kind = h.file:match("([^/]+)%.(%a+)$")
    if pkg and SCRIPT_KINDS[kind] then
      counts[h.file] = (counts[h.file] or 0) + 1
      if counts[h.file] <= MAX_SCRIPT_HITS then
        add("referenced", pkg, tag(kind .. ":" .. h.no, origin[h.target]), trim(h.text))
      end
    end
  end

  local function scan_dirs(dirs, source)
    local hits = find_refs(targets, existing_dirs(dirs))
    if #hits == 0 then
      return
    end
    local files, back = {}, {}
    for _, h in ipairs(hits) do
      for _, v in ipairs(variants(h.file)) do
        if not back[v] then
          back[v] = h.file
          files[#files + 1] = v
        end
      end
    end
    local owner = {}
    for _, o in ipairs(find_owners(files, "list")) do
      owner[back[o.path]] = o.pkg
    end
    for _, h in ipairs(hits) do
      local pkg = owner[h.file] or (h.file:match("^/etc/") and "(local)") or "(unowned)"
      local src = source .. " " .. h.file:match("[^/]+$") .. ":" .. h.no
      add("referenced", pkg, tag(src, origin[h.target]), trim(h.text))
    end
  end
  scan_dirs(UNIT_DIRS, "unit")
  scan_dirs(TMPFILES_DIRS, "tmpfiles")

  local alt = alternatives_info(path)
  if alt then
    add("referenced", "update-alternatives", "alternative", alt)
  end

  table.sort(ev, function(a, b)
    if ORDER[a.conf] ~= ORDER[b.conf] then
      return ORDER[a.conf] < ORDER[b.conf]
    end
    return a.idx < b.idx
  end)

  return { path = path, exists = exists(path), resolved = resolved, evidence = ev }
end

local function render_text(r)
  io.write(r.path, r.exists and "" or " (does not exist)", "\n")
  if r.resolved ~= "" and r.resolved ~= r.path then
    io.write("  resolves to ", r.resolved, "\n")
  end
  if #r.evidence == 0 then
    io.write("  unowned, no known creator\n")
    return
  end
  for _, e in ipairs(r.evidence) do
    io.write(string.format("  %-10s %-26s %-30s %s\n", e.conf, e.pkg, e.source, e.detail))
  end
end

local JSON_ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function json_str(s)
  local escaped = s:gsub('[%c"\\]', function(c)
    return JSON_ESCAPES[c] or string.format("\\u%04x", c:byte())
  end)
  return '"' .. escaped .. '"'
end

local function render_json(results)
  local parts = {}
  for _, r in ipairs(results) do
    local evs = {}
    for _, e in ipairs(r.evidence) do
      evs[#evs + 1] = string.format(
        '{"confidence":%s,"package":%s,"source":%s,"detail":%s}',
        json_str(e.conf), json_str(e.pkg), json_str(e.source), json_str(e.detail)
      )
    end
    parts[#parts + 1] = string.format(
      '{"path":%s,"exists":%s,"resolved":%s,"evidence":[%s]}',
      json_str(r.path), tostring(r.exists), json_str(r.resolved), table.concat(evs, ",")
    )
  end
  io.write("[", table.concat(parts, ","), "]\n")
end

local function parse_args(argv)
  local opts = { json = false, queries = {} }
  local queries_only = false
  for _, a in ipairs(argv) do
    if queries_only or a:sub(1, 1) ~= "-" then
      opts.queries[#opts.queries + 1] = a
    elseif a == "--" then
      queries_only = true
    elseif a == "--json" then
      opts.json = true
    elseif a == "-h" or a == "--help" then
      opts.help = true
    elseif a == "--version" then
      opts.version = true
    else
      return nil, "unknown option: " .. a
    end
  end
  return opts
end

local function main(argv)
  local opts, err = parse_args(argv)
  if not opts then
    io.stderr:write("why: ", err, "\n", USAGE)
    return 2
  end
  if opts.help then
    io.write(USAGE)
    return 0
  end
  if opts.version then
    io.write("why ", VERSION, "\n")
    return 0
  end
  if #opts.queries == 0 then
    io.stderr:write(USAGE)
    return 2
  end

  local status = 0
  local results = {}
  for _, q in ipairs(opts.queries) do
    if q:match("^:%d+$") or q:match("^user:.+") then
      io.stderr:write("why: query kind not implemented yet: ", q, "\n")
      status = 2
    else
      local r = query_path(q)
      results[#results + 1] = r
      if #r.evidence == 0 and status == 0 then
        status = 1
      end
    end
  end

  if opts.json then
    render_json(results)
  else
    for _, r in ipairs(results) do
      render_text(r)
    end
  end
  return status
end

os.exit(main(arg or {}))
