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

## Responsible use of AI

This project follows the position Debian adopted in its 2026 general resolution "Responsible Use of Generative AI" (https://www.debian.org/vote/2026/vote_002), with one addition on training, below.

- AI tools are neither required nor forbidden. Every contribution is held to the same standards of correctness, tests, maintainability and license compliance, however it was produced.
- You are responsible for everything you submit. Read, test, and understand AI-assisted output before submitting it, and be ready to explain and defend it. Submitting unreviewed generated output is not acceptable.
- Disclosure of AI assistance is encouraged but not required. A commit trailer such as `Assisted-by:` works.
- The legal status of generated output is unsettled. Consider where output may come from and do not submit material whose licensing you cannot reasonably justify. Everything contributed is under the license in `LICENSE`.
- Do not send non-public material to third-party AI services: embargoed security reports, private communications, credentials, keys.
- Bulk or automated changes, such as mass pull requests or automated issue filing, need prior discussion in an issue and a human who oversees the process and answers for its output.
- Maintainers may close submissions that show no sign of human review.

### No AI training

The maintainers do not consent to the use of this repository's content (source, documentation, issues, pull requests, discussions) to train or fine-tune machine learning models. Contributors are asked not to use tools or services that retain code from this project for model training. By contributing you acknowledge this policy.

The project stays under the MIT license in `LICENSE`, which grants these rights regardless. This policy is therefore a stated position and a request, not a license restriction.

## Branches, commits and pull requests

- Never commit directly to the default branch. Every change lives on its own topic branch and goes through a pull request.
- One topic per branch and per pull request. Name branches `feature/<topic>`, `fix/<topic>`, `docs/<topic>`, `ci/<topic>` or `refactor/<topic>`.
- Branch from the current default branch. Keep pull requests small enough to review in one sitting.
- One logical change per commit, imperative subject line, under 72 characters.
- Fill in every section of the pull request template. A good description explains why the change is needed, how it works, what was tested and what was not, and what is left for later. "None" is a valid answer for a section, an empty section is not.

## Bugs

Open an issue at https://github.com/damiandaniel/why.lua/issues. Include the command, the `--json` output, the distribution and release, and `lua5.4 -v`.
