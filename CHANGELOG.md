# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-12-22

The first public release: the personal toolkit becomes an English open-source project.

### Added
- `bin/goh` - one entry point (`goh <command>`, `goh help`, `goh config`, `goh test`).
- `GOH::Config` - finds the game, the Workshop folder and the profile folder through Steam
  (`libraryfolders.vdf`, `appmanifest_400750.acf`, the Windows registry, Linux/Proton
  paths); overridable with `goh-tools.conf` or `GOH_*` environment variables.
- Test suite in `t/` on synthetic data (paks incl. ZIP64, DDS/PNG/TGA, the GEM2 parser,
  the corpus, Steam detection, the guard hook, every CLI tool) and GitHub Actions on
  Windows and Linux.
- `--help` for every tool; consistent exit codes (0 ok, 1 check failed, 2 wrong call).
- `tools/preview.pl`: `--mod` / `--no-mod`, `GOH_FONT` (`none` to render without labels);
  renders without text instead of failing when ffmpeg is missing.
- `tools/lab.pl`: probe read-out codes from a table file (`probe_codes`) instead of
  hard-coded values; configurable lab folder and install script.
- `tools/snapshot-upstream.pl` and `report.pl`: `patch_resource` / `patch_upstream` for
  projects whose files are not in `<patch>/resource`.
- `bin/goh.cmd` finds Perl (PATH, Git for Windows, Strawberry); every script also works when
  Git's Perl is given a backslash path (`perl tools\preflight.pl` from PowerShell).
- `examples/` (an assembly file, the probe-code table and one-off scripts from a real
  co-op patch), `goh-tools.conf.example`, `cpanfile`, `LICENSE` (MIT), `CONTRIBUTING.md`,
  issue templates.

### Changed
- Everything is in English: documentation, comments, messages, command and option names.
  Tools moved and were renamed (`narzedzia/` and `test/` -> `tools/`, modules ->
  `lib/GOH/`, `hooks/straznik.pl` -> `hooks/guard.pl`, ...). The README has the full table.
- The corpus is built with `GOH::Pak` instead of `unzip` (no external tools needed) and
  lives in `data/corpus/`; preflight and snapshot-upstream read paks with `GOH::Pak` too.
- The dictionary is generated into `data/dictionary/` (`tables.txt`, `enums.txt`) and is
  no longer committed - it is derived from the game binary and specific to one build.
- `tools/preflight.pl`, `report.pl`, `snapshot-upstream.pl` and `lab.pl` take the mod,
  package, patch and lab folders from options or `goh-tools.conf` instead of hard-coded
  paths.
- The guard hook protects the game and Workshop folders wherever Steam installed them,
  not only at the default Steam path; it accepts English config keys and `# guard:`.

### Fixed
- `tools/preflight.pl`: loose `.def` files anywhere under the mod's `entity/` count as
  existing entities (before, only one folder was looked at - false "missing entity"
  warnings).
- `GOH::Corpus::check_keys`: when a file contained both a correct key and the same key in
  another letter case, the wrongly-cased one was reported as "missing" (an error) instead
  of "another case".

### Deprecated
- The pre-0.1.0 Polish paths (`narzedzia/*`, `test/*`, `pe/goh.pl`, `pe/slownik.pl`,
  `hooks/straznik.pl`, `instaluj-skille.sh`, three `docs/` pages) remain as thin aliases
  and will be removed in 0.2.0.

### Removed
- `data/slownik/tablice.txt` and `enumy.txt` from the repository (regenerate with
  `perl bin/goh dictionary`).

[Unreleased]: https://github.com/Timi2424/goh-tools/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Timi2424/goh-tools/releases/tag/v0.1.0
