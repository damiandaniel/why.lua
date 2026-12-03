# Changelog

## 0.1.0

- Path query: dpkg file lists, conffiles, diversions, maintainer scripts, systemd units, tmpfiles.d, update-alternatives
- Merged-usr aware matching, symlink target resolution
- `--json` output, multiple queries per invocation
- Overrides for fixtures via `WHY_DPKG_INFO`, `WHY_UNIT_DIRS`, `WHY_TMPFILES_DIRS`
- Port and user queries are stubs and exit with status 2
