# why

Explain where a path on a Debian or Ubuntu system comes from.

`why` stitches together data that already exists locally (dpkg database, maintainer scripts, systemd units, tmpfiles.d, alternatives) and answers "which package created or references this, and how do I know?". Every answer is a list of evidence items with a confidence level. No evidence means it says so instead of guessing.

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
| `owned`      | listed in the dpkg database: file list, conffile, or diversion       |
| `referenced` | named in a maintainer script, unit file, tmpfiles.d entry, or alternative |
| `inferred`   | reserved for heuristics, not used yet                                |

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
| `:PORT`     | not implemented |
| `user:NAME` | not implemented |

Exit status: `0` evidence for every query, `1` at least one query without evidence, `2` usage error or unsupported query kind.

`--json` prints one object per query: `path`, `exists`, `resolved`, and `evidence` (`confidence`, `package`, `source`, `detail`).

## Data sources for path queries

- `/var/lib/dpkg/info/*.list` and `*.conffiles` (obsolete conffiles are flagged)
- `dpkg-divert --list`
- maintainer scripts: `preinst`, `postinst`, `prerm`, `postrm`, `config`
- systemd unit directories and tmpfiles.d directories, with the owning package of the file that references the path
- `update-alternatives --query`

Matching is on literal paths with boundary checks, merged-usr aliases (`/bin` and `/usr/bin`) are treated as the same path.

## Limitations

- Files created at runtime by a daemon cannot be attributed from static data.
- Paths built from shell variables in maintainer scripts are not found.
- Directories shared by many packages produce a summary line instead of a list.
- Only the dpkg database of the running system is read.

## Configuration

Used by the test suite, also useful for inspecting a chroot or a copied dpkg database.

| variable             | default                                                         |
|----------------------|-----------------------------------------------------------------|
| `WHY_DPKG_INFO`      | `/var/lib/dpkg/info`                                            |
| `WHY_UNIT_DIRS`      | `/usr/lib/systemd/system:/lib/systemd/system:/etc/systemd/system` |
| `WHY_TMPFILES_DIRS`  | `/usr/lib/tmpfiles.d:/etc/tmpfiles.d:/run/tmpfiles.d`           |

## Development

```
make lint
make test
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Roadmap

1. `:PORT`: `ss` to PID, cgroup to unit, `FragmentPath` to package, socket activation
2. `user:NAME`: sysusers.d entries, `adduser`/`useradd` calls in maintainer scripts, owned files
3. History: first install and upgrades from `/var/log/dpkg.log` and apt history

## License

MIT, see [LICENSE](LICENSE).
