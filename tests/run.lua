local LUA = os.getenv("LUA") or arg[-1] or "lua5.4"
local here = arg[0]:match("^(.*)/[^/]*$") or "."
local WHY = here .. "/../why.lua"

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function capture(cmd)
  local p = assert(io.popen(cmd))
  local out = p:read("a")
  p:close()
  return (out:gsub("\n$", ""))
end

local FIX = capture("mktemp -d")
os.execute("cp -R " .. quote(here .. "/fixtures") .. "/. " .. quote(FIX))
local multiarch = assert(io.open(FIX .. "/info/bar:amd64.list", "w"))
multiarch:write("/.\n/usr/lib/x86_64-linux-gnu/libbar.so.1\n")
multiarch:close()

local function run_why(args)
  local cmd = table.concat({
    "env",
    "WHY_DPKG_INFO=" .. quote(FIX .. "/info"),
    "WHY_UNIT_DIRS=" .. quote(FIX .. "/units"),
    "WHY_TMPFILES_DIRS=" .. quote(FIX .. "/tmpfiles.d"),
    LUA, quote(WHY), args, "2>&1",
  }, " ")
  local p = assert(io.popen(cmd))
  local out = p:read("a")
  local _, _, code = p:close()
  return out, code
end

local cases = {
  {
    name = "conffile with script reference and boundary check",
    args = "/etc/foo.conf",
    code = 0,
    contains = { "file list", "conffile", "foo ", "postinst:4", "sed -i" },
    absent = { "foo.conf.bak", "(target)" },
  },
  {
    name = "merged-usr alias",
    args = "/bin/foo",
    code = 0,
    contains = { "file list", "/usr/bin/foo" },
  },
  {
    name = "missing path without evidence",
    args = "/nonexistent/zzz",
    code = 1,
    contains = { "does not exist", "unowned, no known creator" },
  },
  {
    name = "obsolete conffile",
    args = "/etc/old.conf",
    code = 0,
    contains = { "conffile", "(obsolete)" },
  },
  {
    name = "script, unit and tmpfiles references",
    args = "/var/lib/foo",
    code = 0,
    contains = { "postinst:3", "unit foo.service:2", "tmpfiles foo.conf:1", "(unowned)" },
  },
  {
    name = "multiarch package name",
    args = "/usr/lib/x86_64-linux-gnu/libbar.so.1",
    code = 0,
    contains = { "bar:amd64" },
  },
  {
    name = "several queries, worst status wins",
    args = "/etc/foo.conf /nonexistent/zzz",
    code = 1,
    contains = { "/etc/foo.conf", "/nonexistent/zzz" },
  },
  {
    name = "json output",
    args = "--json /etc/foo.conf",
    code = 0,
    contains = { '"confidence":"owned"', '"package":"foo"', '"exists":false' },
    prefix = "[",
  },
  {
    name = "unsupported query kind",
    args = ":22",
    code = 2,
    contains = { "not implemented" },
  },
  {
    name = "help",
    args = "--help",
    code = 0,
    contains = { "usage:" },
  },
  {
    name = "version",
    args = "--version",
    code = 0,
    contains = { "why " },
  },
  {
    name = "no arguments",
    args = "",
    code = 2,
    contains = { "usage:" },
  },
  {
    name = "unknown option",
    args = "--bogus",
    code = 2,
    contains = { "unknown option" },
  },
}

local failed = 0
for _, c in ipairs(cases) do
  local out, code = run_why(c.args)
  local problems = {}
  if code ~= c.code then
    problems[#problems + 1] = "exit " .. tostring(code) .. ", expected " .. c.code
  end
  for _, s in ipairs(c.contains or {}) do
    if not out:find(s, 1, true) then
      problems[#problems + 1] = "missing: " .. s
    end
  end
  for _, s in ipairs(c.absent or {}) do
    if out:find(s, 1, true) then
      problems[#problems + 1] = "unexpected: " .. s
    end
  end
  if c.prefix and out:sub(1, #c.prefix) ~= c.prefix then
    problems[#problems + 1] = "output does not start with " .. c.prefix
  end
  if #problems == 0 then
    io.write("ok   ", c.name, "\n")
  else
    failed = failed + 1
    io.write("FAIL ", c.name, "\n")
    for _, p in ipairs(problems) do
      io.write("       ", p, "\n")
    end
    io.write("       output:\n", out, "\n")
  end
end

os.execute("rm -rf " .. quote(FIX))
io.write(string.format("%d/%d passed\n", #cases - failed, #cases))
os.exit(failed == 0 and 0 or 1)
