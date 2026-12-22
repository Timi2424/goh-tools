# goh-tools

[![test](https://github.com/Timi2424/goh-tools/actions/workflows/test.yml/badge.svg)](https://github.com/Timi2424/goh-tools/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Perl 5.14+](https://img.shields.io/badge/perl-5.14%2B%2C%20core%20only-39457E.svg)
![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Linux-lightgrey.svg)

Modding tools for **Call to Arms - Gates of Hell: Ostfront** and other games on the
**GEM2** engine: check your files before the game crashes on them, find out whether a
name is real, look inside paks and textures, render models without launching the game,
and dig through the game binary when nothing else answers.

![preview.pl rendering an assembly of seven trench pieces and a camouflage net](docs/img/preview-assembly.png)

*`tools/preview.pl` - top view, elevation and two isometric views of an assembly, with
obstacles, bones and dimensions, from the game's own paks. No game, no 3D editor.*

---

## The problem

GEM2 data formats are **not documented**. An unknown action name, a condition term that
does not exist, a missing entity, a macro short of one parameter - and the engine does
one of three things:

- **nothing** - the line is silently ignored, the mission just does not do what you wrote;
- **a log line** - sometimes in `game.log`, sometimes only in a crash file you did not know existed;
- **a crash** - the engine does not check the result and dereferences a null.

Silence in the log does not tell success from failure: a successful spawn logs nothing
either. So modding turns into guessing, and every wrong guess costs a game restart and a
lost battle.

These tools exist so you do not have to guess. They were built while making a co-op
patch for a large Workshop mod, after a day in which a paratrooper drop took a dozen
attempts and two crashes - every one of them caused by syntax that *looked* right.

## What it does

| | |
|---|---|
| **Catch crashes before launch** | `preflight` checks a mod: braces, the silent `}{"name"` glued line, unsubstituted `%macro` parameters, `{spawn}` of entities that do not exist, action/term names unknown to the engine, `.ext`/`.def` keys the game never uses |
| **"Does this name exist, and where may I use it?"** | `context` answers from two sources: a dictionary extracted from the game binary, and an index of every name in the game's own files, per file type |
| **A fast test loop** | `lab` drives the mission-editor loop (seconds per run instead of minutes) and reads the result: probes from the log, crashes, screenshots |
| **Prove code runs** | `snippets/probes.inc` - ready blocks that force the engine to say "I got here" |
| **Paks, textures, models** | read `.pak` (ZIP64) files, convert DDS <-> PNG/TGA, render models and assemblies to PNG, scale models |
| **The binary** | a PE harness for `call_to_arms.exe`: functions from `.pdata`, strings, xrefs, RTTI, a partial x86-64 disassembler, and the extractor of the script syntax dictionary |
| **Guard rails for AI assistants** | a Claude Code hook that stops writes into the game and mod folders that bypass your deploy scripts, plus two skills with the hard-won rules |

Pure Perl, **core modules only** - it runs with the Perl that ships with Git for Windows.

## Quickstart

```bash
git clone https://github.com/Timi2424/goh-tools.git
cd goh-tools
perl bin/goh config                 # finds the game through Steam (libraryfolders.vdf)
perl bin/goh dictionary             # extract the script syntax from your game binary (~10 s)
perl bin/goh preflight --mod <workshop id or folder>
```

Then, for example:

```bash
perl bin/goh context TravelAltitude          # is this a real .ext key? (it is not - it crashed the game)
perl bin/goh check-file my_mod/set/units.set # braces, glued lines, non-ASCII
perl bin/goh preview trench_modular -o trench.png
perl bin/goh dds topng texture.dds out.png
perl bin/goh test                            # the test suite, no game needed
```

`perl bin/goh help` lists every command; `perl bin/goh <command> --help` explains one.
On Windows `bin\goh.cmd <command>` works from cmd and PowerShell.

**Requirements:** Perl 5.14+ (the one in Git for Windows is fine, so is Strawberry Perl),
the game installed through Steam. Optional: `ffmpeg` for text labels in rendered images.

**Configuration** is optional. The game, the Workshop folder and your profile folder
(`Documents/My Games/gates of hell`) are detected automatically. To point at your own mod,
package or lab missions, copy [`goh-tools.conf.example`](goh-tools.conf.example) to
`goh-tools.conf`, or use environment variables (`GOH_GAME_DIR`, `GOH_MOD`, ...).

## What it looks like

An abridged example of a preflight run on a mod with four typical mistakes:

```
$ perl bin/goh preflight --mod 1234567890
mod: C:/Program Files (x86)/Steam/steamapps/workshop/content/400750/1234567890
=== loose files in the mod: 24 (yours: 24) ===

--- braces and glued lines ---
  ERROR set/multiplayer/units/conquest/units_ger.set:412  glued line }{"name" - the parser will swallow this block

--- unsubstituted macro parameters ---
  ERROR set/multiplayer/units/conquest/units_ger.set  unsubstituted %crew8

--- action and term names vs the dictionary from the binary ---
  ERROR map/multi/dcg_script.inc:88  condition term "time" - the engine knows no such name

--- .ext/.def keys vs game files ---
  ERROR entity/vehicle/airborne_drop_plane.ext:42  {TravelAltitude}  NOWHERE in the game files - this is what TravelAltitude looked like before the crash
  ...
====================================================
errors: 4    warnings: 0
>>> DO NOT LAUNCH, fix the errors
```

And `context` on a real install - one name the engine uses, one that only looked real:

```
$ perl bin/goh context crew_emit TravelAltitude
  crew_emit
-- dictionary from the binary --
  C++ class                      context    parameters
  Interaction::eAction_CrewEmit  entity     -
-- occurrences in real files (no comments, not your own files) --
  type         files   {name   {"name parameter   example
  .inc             9      53        0         0   interaction_entity/airborne.inc
-- verdict --
  .inc       key {crew_emit ...}

  TravelAltitude
-- dictionary from the binary --
  NOT IN THE BINARY. If it is not below either - the name does not exist.
-- occurrences in real files (no comments, not your own files) --
  NONE. Neither in the binary nor in the game files - it DOES NOT EXIST.
```

## Tools

| command | script | what it does |
|---|---|---|
| `goh preflight` | [tools/preflight.pl](tools/preflight.pl) | the full pre-launch check of a mod (exit code 1 on errors) |
| `goh check-file` | [tools/check-file.pl](tools/check-file.pl) | one file: braces, depth, glued lines, non-ASCII - for deploy scripts |
| `goh check-keys` | [tools/check-keys.pl](tools/check-keys.pl) | `.ext`/`.def` keys against the game corpus |
| `goh context` | [tools/context.pl](tools/context.pl) | where a name appears: dictionary + real files per type; `--refresh` rebuilds the corpus |
| `goh check-dictionary` | [tools/check-dictionary.pl](tools/check-dictionary.pl) | names used in a folder of files but missing from the dictionary |
| `goh lab` | [tools/lab.pl](tools/lab.pl) | mission-editor lab loop: `start`, `reload`, `result`, `status`, `stop`, `mods` |
| `goh report` | [tools/report.pl](tools/report.pl) | one file with versions, preflight, your delta, log triage, crash log, probes (`tools/report.bat` for double-click) |
| `goh snapshot-upstream` | [tools/snapshot-upstream.pl](tools/snapshot-upstream.pl) | copy the originals of your patched files out of the paks, to diff against |
| `goh mkpak` | [tools/mkpak.pl](tools/mkpak.pl) | pack a folder into a `.pak` |
| `goh dds` | [tools/dds.pl](tools/dds.pl) | DDS (DXT1/3/5, raw, DX10) <-> PNG/TGA, `info`, `compare` (PSNR) |
| `goh preview` | [tools/preview.pl](tools/preview.pl) | render a model or an assembly of models to PNG; `--info` for numbers |
| `goh scale-model` | [tools/scale-model.pl](tools/scale-model.pl) | scaled copy of a model, uniform or per axis (bones, obstacles, volumes) |
| `goh dictionary` | [pe/dictionary.pl](pe/dictionary.pl) | extract the script syntax dictionary from the game binary |
| `goh pe` | [pe/harness.pl](pe/harness.pl) | binary harness: `info fn near str xref calls cpp rtti dump dis pattern strblock` |
| | [tools/perf/record.ps1](tools/perf/record.ps1) | performance recorder: busiest game thread, GPU, per battle |
| | [tools/pdftext.ps1](tools/pdftext.ps1) | text out of the official editor PDFs |
| | [hooks/guard.pl](hooks/guard.pl) | Claude Code `PreToolUse` hook - see below |
| | [snippets/probes.inc](snippets/probes.inc) | probe blocks to paste into game files |
| | [lib/GOH/](lib/GOH/) | the shared modules: `Config` (Steam detection), `Pak`, `Script` (parser + checks), `Corpus`, `Probes` |

## How it works

**1. The dictionary from the binary.** The engine registers its script actions and
condition terms in tables of `{ const char* name, factory }` pairs in `.data`. A name in
such a table has no reference in the code, so a plain string search finds nothing useful.
`pe/dictionary.pl` scans the data sections for pointer pairs, follows each factory to the
`LEA` of its vtable, reads the RTTI record in front of the vtable to get the C++ class
(`Helper::eTerm_near`, `Interaction::eAction_Spawn`), and collects the strings used in the
class's virtual methods - which are the parameter names it accepts. `.pdata` gives exact
function bounds even without symbols. Result: ~740 names in 110 registries, split by class
into trigger actions, condition terms and entity-script actions.
[More](docs/binary-analysis.md).

**2. The corpus from the paks.** A name being in the binary does not mean it is allowed
in *your* file - `TravelAltitude` is in the exe, and as a `.ext` key it crashes the game.
So `GOH::Corpus` pulls every text file out of the game's (and your configured mods')
paks and indexes every name by file type and form: key `{name}`, block `{"name"}` or
parameter. The rule the tools enforce: **an occurrence in a real file of the same type is
the only reliable proof that syntax is allowed.** Comments and your own loose files never
count as evidence.

**3. A real parser, not regexes.** `{"name"}` in a `.mi` is a trigger action in one place
and a unit name in another. `GOH::Script` parses the brace tree and knows the two
grammars (mission scripts, entity scripts), including `switch/case`, editor-disabled
`##` actions and macro bodies. The same module does the file checks, so preflight, the
shell-script check and the dictionary check can never disagree.

**4. Probes and the lab loop.** Because silence proves nothing, you first prove the code
ran: a deliberately missing waypoint makes the engine log `Waypoint 999999 not found`, a
deliberately wrong key makes it print the file and line (in the crash log, not
`game.log`). `lab.pl` turns the mission editor into a test runner: it checks and installs
your lab missions, sets the active mods, puts a marker in the log, and afterwards reads
only what happened since the marker - probe hits, numbers encoded in waypoint IDs,
crashes, screenshots - and warns when the editor ran its own stale copy of the mission.
[More](docs/testing.md).

## Claude Code integration

Two skills and a hook, shared by projects that mod the game with an AI assistant:

| | where | why |
|---|---|---|
| skill `gem2-modding` | `.claude/skills/` | the working rules: syntax only from real game files, what crashes, reading the log, the binary |
| skill `campaign-save` | `.claude/skills/` | safe editing of a dynamic campaign `.sav` |
| guard | `hooks/guard.pl` | `PreToolUse` hook: nothing gets written into the game install or Workshop mods except through your project's own scripts; no backup copies in game folders. Escape hatch: `# guard: <reason>` in the command, logged |

```bash
bash install-skills.sh        # skills -> ~/.claude/skills
perl bin/goh test t/guard.t   # the guard's tests
```

A project wires the guard into its `.claude/settings.json` with its own config (extra
protected paths, allowed deploy scripts, log, a hint) - the format is in the header of
`hooks/guard.pl`:

```json
{"hooks": {"PreToolUse": [{"matcher": "Bash|PowerShell|Write|Edit|NotebookEdit",
  "hooks": [{"type": "command",
             "command": "perl \"<goh-tools>/hooks/guard.pl\" \"$CLAUDE_PROJECT_DIR/guard.conf\""}]}]}}
```

## Repository layout

```
bin/goh          one entry point for every command
tools/           the command-line tools
pe/              game binary analysis
lib/GOH/         shared Perl modules
hooks/           the Claude Code guard hook
snippets/        probe blocks to paste into game files
examples/        an assembly for preview.pl; scripts and tables from a real co-op patch
docs/            how it works, and what was learned about the engine
t/               tests on synthetic paks, textures, scripts and hook input
data/            generated on your machine, ignored by git
```

## FAQ

**Does this modify my game?**
No. Every tool reads the game and writes into this repository's `data/` folder or where
you tell it to. `preview.pl` even refuses to write into a game or mod folder. The guard
hook exists precisely to keep automated tools out of the game folders.

**Does it include game files?**
No. The repository contains only tools and documentation. The dictionary and the corpus
are generated on your machine from your own install and are git-ignored.

**Windows only?**
The game is Windows-only, so that is where the tools are used, but everything except
`lab` (it talks to the Windows game process) and the PowerShell helpers runs on Linux too -
including against a Proton install - and CI runs the tests on both.

**Do I need to install Perl modules?**
No. Only core modules are used ([cpanfile](cpanfile) lists them for completeness).

**The game updated and things look off.**
Regenerate what is build-specific: `perl bin/goh dictionary` and
`perl bin/goh context --refresh`. Binary offsets never carry over between builds; the
tools recompute everything instead of storing addresses.

**Other GEM2 games?**
The pak reader, DDS converter, parser and harness are engine-level. Paths and the Steam
app id are Gates of Hell defaults; point `GOH_GAME_DIR` elsewhere to experiment.

**I used the old Polish script names.**
They still work - see below.

## Renamed in 0.1.0

The tools used to have Polish names. The old paths are kept as thin deprecated aliases
(with the old Polish commands and options still accepted), so existing scripts and hooks
keep working; they will be removed in 0.2.0.

| before 0.1.0 | now |
|---|---|
| `narzedzia/Pak.pm` (`Pak::czytaj`, `lista`, `jest`) | `lib/GOH/Pak.pm` (`GOH::Pak::read_file`, `list_files`, `has_file`) |
| `narzedzia/dds.pl` | `tools/dds.pl` |
| `narzedzia/podglad.pl` | `tools/preview.pl` |
| `narzedzia/skaluj-model.pl` | `tools/scale-model.pl` |
| `narzedzia/perf/rejestruj.ps1`, `podsumuj.ps1` | `tools/perf/record.ps1`, `summarize.ps1` |
| `narzedzia/zlozenia/plot-kwadrat.txt` | `examples/assemblies/plot-square.txt` |
| `test/preflight.pl` | `tools/preflight.pl` |
| `test/sprawdz-plik.pl` | `tools/check-file.pl` |
| `test/sprawdz-klucze.pl` | `tools/check-keys.pl` |
| `test/sprawdz-slownik.pl` | `tools/check-dictionary.pl` |
| `test/kontekst.pl` (`--odswiez`) | `tools/context.pl` (`--refresh`) |
| `test/lab.pl` (`przeladuj`, `wynik`, `stan`, `mody`) | `tools/lab.pl` (`reload`, `result`, `status`, `mods`) |
| `test/raport.pl`, `raport.bat` | `tools/report.pl`, `tools/report.bat` |
| `test/mkpak.pl` | `tools/mkpak.pl` |
| `test/snapshot-upstream.pl` | `tools/snapshot-upstream.pl` |
| `test/sondy.inc` | `snippets/probes.inc` |
| `test/gem2.pm`, `korpus.pm`, `sondy.pm` | `lib/GOH/Script.pm`, `Corpus.pm`, `Probes.pm` |
| `test/straznik.t.pl` | `t/guard.t` |
| `test/pdftext.ps1` | `tools/pdftext.ps1` |
| `pe/goh.pl` | `pe/harness.pl` |
| `pe/slownik.pl` (`tablice`, `enumy`, `modul`) | `pe/dictionary.pl` (`tables`, `enums`, `module`) |
| `data/slownik/tablice.txt`, `enumy.txt` | `data/dictionary/tables.txt`, `enums.txt` (generated, not in git) |
| `hooks/straznik.pl` (`straznik.conf`, `# straznik:`) | `hooks/guard.pl` (`guard.conf`, `# guard:`; Polish keys still read) |
| `instaluj-skille.sh` | `install-skills.sh` |
| skill `zapis-kampanii` | skill `campaign-save` |
| `patch/` | `examples/hf-coop/patch/` |
| `docs/*.md` (Polish) | English: see [docs/README.md](docs/README.md) |

## Contributing

Bug reports with a log excerpt, new findings about the engine, and tests are all welcome -
see [CONTRIBUTING.md](CONTRIBUTING.md). Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License and disclaimer

[MIT](LICENSE).

This is an unofficial fan project. It is **not affiliated with, endorsed by or supported
by** Barbedwire Studios, Digitalmindsoft, Best Way or 1C Entertainment. *Call to Arms -
Gates of Hell: Ostfront* and *GEM2* are the property of their respective owners. The
repository distributes no game content; the tools read files from your own installation.
