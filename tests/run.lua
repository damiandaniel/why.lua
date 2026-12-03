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

local function write_file(path, text, executable)
  local h = assert(io.open(path, "w"))
  h:write(text)
  h:close()
  if executable then
    os.execute("chmod +x " .. quote(path))
  end
end

os.execute("mkdir -p " .. quote(FIX .. "/bin") .. " " .. quote(FIX .. "/proc/812") .. " " .. quote(FIX .. "/proc/900"))
write_file(FIX .. "/proc/812/cgroup", "0::/system.slice/foo.service\n")
write_file(FIX .. "/proc/900/cgroup", "0::/user.slice/user-1000.slice/session-3.scope\n")
os.execute("ln -s /usr/bin/foo " .. quote(FIX .. "/proc/812/exe"))
os.execute("ln -s /opt/bar " .. quote(FIX .. "/proc/900/exe"))
write_file(FIX .. "/bin/ss", [[#!/bin/sh
cat << 'OUT'
tcp   LISTEN 0      128          0.0.0.0:8080       0.0.0.0:*    users:(("foo",pid=812,fd=3))
tcp   LISTEN 0      128             [::]:8080          [::]:*    users:(("foo",pid=812,fd=4))
tcp   LISTEN 0      128          0.0.0.0:9090       0.0.0.0:*    users:(("bar",pid=900,fd=3))
tcp   LISTEN 0      128          0.0.0.0:7070       0.0.0.0:*
udp   UNCONN 0      0          127.0.0.1:5353       0.0.0.0:*    users:(("foo",pid=812,fd=5))
tcp   LISTEN 0      128          0.0.0.0:2222       0.0.0.0:*    users:(("systemd",pid=1,fd=40))
OUT
]], true)
write_file(FIX .. "/bin/systemctl", [[#!/bin/sh
for last; do :; done
case "$1" in
  list-sockets)
    echo "0.0.0.0:2222 foo.socket foo.service"
    ;;
  show)
    case "$last" in
      foo.service)
        echo "FragmentPath=/lib/systemd/system/foo.service"
        echo "DropInPaths=/etc/systemd/system/foo.service.d/override.conf"
        ;;
      foo.socket)
        echo "FragmentPath=/lib/systemd/system/foo.socket"
        echo "DropInPaths="
        ;;
      *)
        echo "FragmentPath="
        echo "DropInPaths="
        ;;
    esac
    ;;
esac
]], true)

local function run_why(args, extra_env)
  local cmd = table.concat({
    "env",
    "WHY_DPKG_INFO=" .. quote(FIX .. "/info"),
    "WHY_UNIT_DIRS=" .. quote(FIX .. "/units"),
    "WHY_TMPFILES_DIRS=" .. quote(FIX .. "/tmpfiles.d"),
    "WHY_PROC=" .. quote(FIX .. "/proc"),
    "WHY_SS=" .. quote(FIX .. "/bin/ss"),
    "WHY_SYSTEMCTL=" .. quote(FIX .. "/bin/systemctl"),
    "WHY_SERVICES=" .. quote(FIX .. "/services"),
    extra_env or "",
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
    args = "user:foo",
    code = 2,
    contains = { "not implemented" },
  },
  {
    name = "port with service, executable, cgroup unit and drop-in",
    args = ":8080",
    code = 0,
    contains = {
      "observed", "tcp 0.0.0.0:8080 pid 812 (foo)", "tcp [::]:8080 pid 812 (foo)",
      "executable", "/usr/bin/foo", "pid 812 runs in foo.service",
      "unit file", "/lib/systemd/system/foo.service", "drop-in", "(local)", "override.conf",
      "inferred", "http-alt 8080/tcp",
    },
  },
  {
    name = "port with unowned executable and scope without unit file",
    args = ":9090",
    code = 0,
    contains = { "(unowned)", "/opt/bar", "pid 900 runs in session-3.scope" },
    absent = { "unit file" },
  },
  {
    name = "port whose process is not visible",
    args = ":7070",
    code = 0,
    contains = { "process not visible" },
  },
  {
    name = "udp port",
    args = ":5353",
    code = 0,
    contains = { "udp 127.0.0.1:5353 pid 812 (foo)" },
  },
  {
    name = "socket-activated port",
    args = ":2222",
    code = 0,
    contains = {
      "pid 1 (systemd)", "socket unit", "foo.socket listens on 0.0.0.0:2222 and activates foo.service",
      "/lib/systemd/system/foo.socket", "/lib/systemd/system/foo.service",
    },
    absent = { "executable" },
  },
  {
    name = "port without listener",
    args = ":65",
    code = 1,
    contains = { "nothing listening or socket-activated" },
  },
  {
    name = "registered name alone is not evidence",
    args = ":22",
    code = 1,
    contains = { "nothing listening or socket-activated", "ssh 22/tcp" },
  },
  {
    name = "invalid port",
    args = ":70000",
    code = 2,
    contains = { "invalid port" },
  },
  {
    name = "port zero is invalid",
    args = ":0",
    code = 2,
    contains = { "invalid port" },
  },
  {
    name = "missing ss",
    args = ":8080",
    env = "WHY_SS=/nonexistent/ss",
    code = 2,
    contains = { "ss not found" },
  },
  {
    name = "missing systemctl keeps process evidence",
    args = ":8080",
    env = "WHY_SYSTEMCTL=/nonexistent/systemctl",
    code = 0,
    contains = { "systemctl not found", "pid 812 runs in foo.service", "executable" },
    absent = { "unit file" },
  },
  {
    name = "json port output",
    args = "--json :8080",
    code = 0,
    contains = { '"kind":"port"', '"port":8080', '"found":true', '"confidence":"observed"' },
    prefix = "[",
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
  local out, code = run_why(c.args, c.env)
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
