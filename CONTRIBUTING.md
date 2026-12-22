# Contributing

Thanks for wanting to help. This project is mostly knowledge about an undocumented engine,
wrapped in tools - so a confirmed finding is as valuable as code.

## Reporting a bug

Use the issue template. The most useful report has:

- the command you ran and its full output;
- `perl bin/goh config` (it shows which game, Workshop and profile folders were detected);
- for a game-side problem: the relevant lines of `game.log` **and** of the newest
  `log/minidumps/*.crash.mdmp.log` - parse errors only appear in the latter.
  `perl bin/goh report` collects all of it into `data/report.txt`.

Please do not attach game files or paks - point to the path inside the pak instead.

## Sharing a finding about the engine

"Syntax X works / does not work" is only useful with evidence. Use the finding template and
include at least one of:

- an occurrence in a real game file of the same type (`perl bin/goh context <name>`);
- a lab run: the mission fragment and what `perl bin/goh lab result` printed;
- a log line or a crash log excerpt.

A name being present in the binary is not evidence that it is allowed - see
[docs/lessons.md](docs/lessons.md).

## Code

- **Perl, core modules only.** The tools must run with the Perl that ships with Git for
  Windows; no CPAN dependencies.
- Shared logic goes into `lib/GOH/` - there is exactly one copy of each check (the parser,
  the brace check, the corpus rules). Tools are thin.
- Every tool has a `--help`, exits 0 on success, 1 when its check finds errors, 2 on a
  wrong call.
- Read and write game files in `:raw` mode - the engine needs the original CRLF line
  endings. `.gitattributes` keeps git from touching them.
- Never write into the game install or a Workshop folder from a tool. Output goes to
  `data/` or to a path the user gives.
- Game paths come from `GOH::Config` (Steam detection, `goh-tools.conf`, `GOH_*`
  variables) - no hard-coded user paths.
- Keep comments explaining *why* (the incident or measurement behind a rule); that is the
  part nobody can rediscover from the code.

## Tests

```bash
perl bin/goh test          # or: prove t
```

Tests run without the game: they build synthetic paks (including ZIP64), textures, models
and mission files on the fly. New behaviour needs a test in `t/`. CI runs the suite on
Windows and Linux.

## Pull requests

- One topic per pull request; describe what you verified and how.
- Update `CHANGELOG.md` under "Unreleased".
- Documentation is in English.
