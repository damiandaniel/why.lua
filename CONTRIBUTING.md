# Contributing

## Setup

Requirements: Lua 5.4, `luacheck`, `make`, GNU `grep`, `readlink`, and `dpkg`.

```
make lint
make test
```

`LUA=lua5.4` selects the interpreter. Tests never touch the host dpkg database: they run against `tests/fixtures` through `WHY_DPKG_INFO`, `WHY_UNIT_DIRS` and `WHY_TMPFILES_DIRS`.

## Rules

- Every behavior change needs a case in `tests/run.lua` and, if needed, a fixture.
- No new runtime dependencies. The tool must run on a stock Debian or Ubuntu system with only `lua5.4` added.
- The code base carries no comments. Names and structure carry the meaning.
- Evidence must name its source. If nothing is found, report that. Never guess an owner.
- Shell commands are built with `quote()`. Every external string goes through it.

## Adding a query kind

1. Add a `query_*` function returning the same result shape as `query_path`.
2. Dispatch it in `main` and remove it from the not-implemented check.
3. Add fixtures and cases, document it in `README.md` and `why.1`.

## Commits and pull requests

One logical change per commit, imperative subject line, under 72 characters. Fill in the pull request template.

## Bugs

Open an issue at https://github.com/damiandaniel/why.lua/issues. Include the command, the `--json` output, the distribution and release, and `lua5.4 -v`.
