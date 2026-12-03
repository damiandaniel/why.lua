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
local PROC = os.getenv("WHY_PROC") or "/proc"
local SS = os.getenv("WHY_SS") or "ss"
local SYSTEMCTL = os.getenv("WHY_SYSTEMCTL") or "systemctl"
local SERVICES = os.getenv("WHY_SERVICES") or "/etc/services"
local SCRIPT_INCLUDES = { "*.preinst", "*.postinst", "*.prerm", "*.postrm", "*.config" }
local SCRIPT_KINDS = { preinst = true, postinst = true, prerm = true, postrm = true, config = true }
local MERGED = { "bin", "sbin", "lib", "lib32", "lib64", "libx32" }
local ORDER = { observed = 1, owned = 2, referenced = 3, inferred = 4 }
local MAX_SCRIPT_HITS = 3
local MAX_LIST_OWNERS = 5

local USAGE = [[
usage: why [--json] QUERY...
       why --help | --version

queries:
  PATH         who owns, creates, or references this path
  :PORT        who listens on or is socket-activated for this port
  user:NAME    not implemented yet

options:
  --json       machine-readable output
  -h, --help   show this help
  --version    show version

exit status: 0 evidence found for every query, 1 at least one query
without evidence, 2 usage error, unsupported query kind, or missing tool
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

local function have(cmd)
  return os.execute("command -v " .. quote(cmd) .. " >/dev/null 2>&1") == true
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

local function package_of(path)
  local hits = find_owners(variants(path), "list")
  if #hits > 0 then
    return hits[1].pkg
  end
  return nil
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

local JSON_ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function json_str(s)
  local escaped = s:gsub('[%c"\\]', function(c)
    return JSON_ESCAPES[c] or string.format("\\u%04x", c:byte())
  end)
  return '"' .. escaped .. '"'
end

local function sort_evidence(ev)
  table.sort(ev, function(a, b)
    if ORDER[a.conf] ~= ORDER[b.conf] then
      return ORDER[a.conf] < ORDER[b.conf]
    end
    return a.idx < b.idx
  end)
end

local function new_evidence()
  local ev = {}
  local function add(conf, pkg, source, detail)
    ev[#ev + 1] = { conf = conf, pkg = pkg, source = source, detail = detail, idx = #ev + 1 }
  end
  return ev, add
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

  local ev, add = new_evidence()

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

  sort_evidence(ev)

  local notes = {}
  if resolved ~= "" and resolved ~= path then
    notes[#notes + 1] = "resolves to " .. resolved
  end
  local present = exists(path)
  return {
    kind = "path",
    query = path,
    title = path .. (present and "" or " (does not exist)"),
    notes = notes,
    evidence = ev,
    found = #ev > 0,
    empty = "unowned, no known creator",
    json_extra = string.format(
      '"path":%s,"exists":%s,"resolved":%s',
      json_str(path), tostring(present), json_str(resolved)
    ),
  }
end

local function find_listeners(port)
  local out = {}
  for l in lines(run(quote(SS) .. " -H -ltunp")) do
    local proto, addr, rest = l:match("^(%S+)%s+%S+%s+%S+%s+%S+%s+(%S+)%s+%S+%s*(.*)$")
    if proto and tonumber(addr:match(":(%d+)$") or "") == port then
      local procs = {}
      for name, pid in rest:gmatch('%("([^"]+)",pid=(%d+)') do
        procs[#procs + 1] = { name = name, pid = pid }
      end
      out[#out + 1] = { proto = proto, addr = addr, procs = procs }
    end
  end
  return out
end

local function unit_of_pid(pid)
  local f = io.open(PROC .. "/" .. pid .. "/cgroup", "r")
  if not f then
    return nil
  end
  local unit
  for l in f:lines() do
    local cgpath = l:match("^[^:]*:[^:]*:(.*)$")
    if cgpath then
      for comp in cgpath:gmatch("[^/]+") do
        if comp:match("%.service$") or comp:match("%.scope$") then
          unit = comp
        end
      end
    end
  end
  f:close()
  return unit
end

local function exe_of_pid(pid)
  local target = (run("readlink " .. quote(PROC .. "/" .. pid .. "/exe")):gsub("\n$", ""))
  return (target:gsub(" %(deleted%)$", ""))
end

local function unit_files(unit)
  local out = run(quote(SYSTEMCTL) .. " show --no-pager -p FragmentPath -p DropInPaths " .. quote(unit))
  local fragment = out:match("FragmentPath=([^\n]*)")
  local dropins = {}
  for d in (out:match("DropInPaths=([^\n]*)") or ""):gmatch("%S+") do
    dropins[#dropins + 1] = d
  end
  return fragment, dropins
end

local function socket_units(port)
  local res = {}
  for l in lines(run(quote(SYSTEMCTL) .. " list-sockets --no-pager --no-legend")) do
    local listen, unit, activates = l:match("^%s*(%S+)%s+(%S+)%s*(.*)$")
    if listen and tonumber(listen:match(":(%d+)$") or "") == port then
      res[#res + 1] = { listen = listen, unit = unit, activates = trim(activates) }
    end
  end
  return res
end

local function service_names(port)
  local f = io.open(SERVICES, "r")
  if not f then
    return {}
  end
  local out = {}
  for l in f:lines() do
    local name, p, proto = l:match("^(%S+)%s+(%d+)/(%a+)")
    if name and name:sub(1, 1) ~= "#" and tonumber(p) == port then
      out[#out + 1] = name .. " " .. p .. "/" .. proto
    end
  end
  f:close()
  return out
end

local function add_file_evidence(add, path, label)
  local pkg = package_of(path)
  if pkg then
    add("owned", pkg, label, path)
  else
    add("referenced", path:match("^/etc/") and "(local)" or "(unowned)", label, path)
  end
end

local function add_unit_evidence(add, unit)
  local fragment, dropins = unit_files(unit)
  if fragment and fragment ~= "" then
    add_file_evidence(add, fragment, "unit file")
  end
  for _, d in ipairs(dropins) do
    add_file_evidence(add, d, "drop-in")
  end
end

local function query_port(port)
  if not have(SS) then
    return { error = "cannot list sockets: " .. SS .. " not found (package iproute2)" }
  end
  local ev, add = new_evidence()
  local notes = {}
  local has_systemctl = have(SYSTEMCTL)
  if not has_systemctl then
    notes[#notes + 1] = "systemctl not found: unit and socket activation data unavailable"
  end

  local seen_pid, seen_unit = {}, {}
  local function add_unit_once(unit)
    if has_systemctl and not seen_unit[unit] then
      seen_unit[unit] = true
      add_unit_evidence(add, unit)
    end
  end

  for _, l in ipairs(find_listeners(port)) do
    if #l.procs == 0 then
      add("observed", "(runtime)", "listener", l.proto .. " " .. l.addr .. " (process not visible, try as root)")
    end
    for _, pr in ipairs(l.procs) do
      add("observed", "(runtime)", "listener", string.format("%s %s pid %s (%s)", l.proto, l.addr, pr.pid, pr.name))
      if pr.pid ~= "1" and not seen_pid[pr.pid] then
        seen_pid[pr.pid] = true
        local exe = exe_of_pid(pr.pid)
        if exe ~= "" then
          add_file_evidence(add, exe, "executable")
        end
        local unit = unit_of_pid(pr.pid)
        if unit then
          add("observed", "(runtime)", "cgroup", "pid " .. pr.pid .. " runs in " .. unit)
          add_unit_once(unit)
        end
      end
    end
  end

  if has_systemctl then
    for _, s in ipairs(socket_units(port)) do
      local detail = s.unit .. " listens on " .. s.listen .. " and activates " .. s.activates
      add("observed", "(runtime)", "socket unit", detail)
      add_unit_once(s.unit)
      for act in s.activates:gmatch("%S+") do
        add_unit_once(act)
      end
    end
  end

  local found = #ev > 0
  for _, name in ipairs(service_names(port)) do
    add("inferred", "(heuristic)", "/etc/services", name)
  end

  sort_evidence(ev)
  return {
    kind = "port",
    query = ":" .. port,
    title = ":" .. port,
    notes = notes,
    evidence = ev,
    found = found,
    empty = "nothing listening or socket-activated on this port",
    json_extra = '"port":' .. port,
  }
end

local function render_text(r)
  io.write(r.title, "\n")
  for _, n in ipairs(r.notes) do
    io.write("  ", n, "\n")
  end
  if not r.found then
    io.write("  ", r.empty, "\n")
  end
  for _, e in ipairs(r.evidence) do
    io.write(string.format("  %-10s %-26s %-30s %s\n", e.conf, e.pkg, e.source, e.detail))
  end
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
    local ns = {}
    for _, n in ipairs(r.notes) do
      ns[#ns + 1] = json_str(n)
    end
    parts[#parts + 1] = string.format(
      '{"kind":%s,"query":%s,%s,"found":%s,"notes":[%s],"evidence":[%s]}',
      json_str(r.kind), json_str(r.query), r.json_extra, tostring(r.found),
      table.concat(ns, ","), table.concat(evs, ",")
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

local function run_query(q)
  local port = q:match("^:(%d+)$")
  if port then
    local n = tonumber(port)
    if n < 1 or n > 65535 then
      return nil, "invalid port: " .. q
    end
    local r = query_port(n)
    return not r.error and r or nil, r.error
  end
  if q:match("^user:.+") then
    return nil, "query kind not implemented yet: " .. q
  end
  return query_path(q)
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
  local function raise(n)
    if n > status then
      status = n
    end
  end
  local results = {}
  for _, q in ipairs(opts.queries) do
    local r, qerr = run_query(q)
    if not r then
      io.stderr:write("why: ", qerr, "\n")
      raise(2)
    else
      results[#results + 1] = r
      if not r.found then
        raise(1)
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
