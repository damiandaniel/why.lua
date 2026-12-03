# why

Explain where a path or a listening port on a Debian or Ubuntu system comes from.

`why` stitches together data that already exists locally (dpkg database, maintainer scripts, systemd units, tmpfiles.d, alternatives, listening sockets) and answers "which package created or references this, and how do I know?". Every answer is a list of evidence items with a confidence level. No evidence means it says so instead of guessing.

## Example

```
$ why /usr/bin/awk
/usr/bin/awk
  resolves to /usr/bin/mawk
  owned      mawk                       file list (target)             /usr/bin/mawk
  referenced mawk                       postinst:5                     update-alternatives --install /usr/bin/awk awk /usr/bin/mawk 5 \
  referenced mawk                       prerm:5 (target)               update-alternatives --remove awk /usr/bin/mawk
  referenced update-alternatives        alternative                    awk -> /usr/bin/mawk (auto)
```

## Confidence levels

| level        | meaning                                                              |
|--------------|----------------------------------------------------------------------|
| `observed`   | reported by the running system: a listening socket, a process, its cgroup, a socket unit |
| `owned`      | listed in the dpkg database: file list, conffile, or diversion       |
| `referenced` | named in a maintainer script, unit file, tmpfiles.d entry, or alternative, or a file that no package owns |
| `inferred`   | a heuristic, currently the registered service name from `/etc/services` |

`(target)` marks evidence that matched the symlink target of the queried path, not the path itself.

## Install

Requires Lua 5.4, GNU `grep`, `readlink`, and `dpkg`.

```
sudo apt install lua5.4
git clone https://github.com/damiandaniel/why.lua
cd why.lua
sudo make install
```

`PREFIX` and `DESTDIR` are honored. You can also run `./why.lua` directly.

## Usage

```
why [--json] QUERY...
```

| query       | status          |
|-------------|-----------------|
| `PATH`      | implemented     |
| `:PORT`     | implemented     |
| `user:NAME` | not implemented |

Exit status: `0` evidence for every query, `1` at least one query without evidence, `2` usage error or unsupported query kind.

`--json` prints an array with one object per query: `kind`, `query`, `found`, `notes`, `evidence` (`confidence`, `package`, `source`, `detail`), plus `path`, `exists` and `resolved` for path queries or `port` for port queries.

## Data sources for path queries

- `/var/lib/dpkg/info/*.list` and `*.conffiles` (obsolete conffiles are flagged)
- `dpkg-divert --list`
- maintainer scripts: `preinst`, `postinst`, `prerm`, `postrm`, `config`
- systemd unit directories and tmpfiles.d directories, with the owning package of the file that references the path
- `update-alternatives --query`

Matching is on literal paths with boundary checks, merged-usr aliases (`/bin` and `/usr/bin`) are treated as the same path.

## Data sources for port queries

- `ss -ltunp`: listening TCP and UDP sockets on the port, with process and pid
- `/proc/PID/exe` and `/proc/PID/cgroup`: the executable and the systemd unit the process runs in
- `systemctl show`: unit file and drop-ins of that unit
- `systemctl list-sockets`: socket units listening on the port, and the services they activate
- dpkg file lists: the package that owns the executable and the unit files
- `/etc/services`: registered service name, reported as `inferred` and never counted as evidence on its own

A port with only an `/etc/services` entry reports "nothing listening or socket-activated" and exits with status 1.

## Limitations

- Files created at runtime by a daemon cannot be attributed from static data.
- Paths built from shell variables in maintainer scripts are not found.
- Directories shared by many packages produce a summary line instead of a list.
- Only the dpkg database of the running system is read.
- Port queries need `ss` (package `iproute2`). Without `systemctl`, unit and socket activation data is skipped with a note.
- Port queries see processes of other users only when run as root. Otherwise the listener is shown with a note.
- Only listening TCP and UDP sockets are covered, not Unix sockets.
- Unit detection assumes the systemd cgroup layout. Processes in other PID namespaces, such as containers, are not resolved.

## Configuration

Used by the test suite, also useful for inspecting a chroot or a copied dpkg database.

| variable             | default                                                         |
|----------------------|-----------------------------------------------------------------|
| `WHY_DPKG_INFO`      | `/var/lib/dpkg/info`                                            |
| `WHY_UNIT_DIRS`      | `/usr/lib/systemd/system:/lib/systemd/system:/etc/systemd/system` |
| `WHY_TMPFILES_DIRS`  | `/usr/lib/tmpfiles.d:/etc/tmpfiles.d:/run/tmpfiles.d`           |
| `WHY_PROC`           | `/proc`                                                         |
| `WHY_SS`             | `ss`                                                            |
| `WHY_SYSTEMCTL`      | `systemctl`                                                     |
| `WHY_SERVICES`       | `/etc/services`                                                 |

## Development

```
make lint
make test
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Roadmap

1. `user:NAME`: sysusers.d entries, `adduser`/`useradd` calls in maintainer scripts, owned files
2. History: first install and upgrades from `/var/log/dpkg.log` and apt history

## License

MIT, see [LICENSE](LICENSE).
