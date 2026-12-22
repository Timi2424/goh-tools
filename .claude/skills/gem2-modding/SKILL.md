---
name: gem2-modding
description: Modding Call to Arms - Gates of Hell and other GEM2-engine games - editing .set/.inc/.mi/.def files, triggers, entities, breeds, target selectors, .pak archives, binary analysis and reading game.log. Use it for every change to game or mod files, when diagnosing a crash or a co-op desync, and when digging in call_to_arms.exe.
---

# GEM2 modding

GEM2 data formats are **not documented**. An unknown action, condition term, mode or
parameter name ends in one of three ways: silence (the engine ignores it), a log line,
or a **crash** - the engine does not check the result and dereferences a null.

These rules were written after a session in which syntax was invented instead of
checked four times in a row. Each time cost a lost battle or a crash.

## Rule number one

**Before you write any GEM2 syntax, find it in someone else's working file.**

Action name, condition term, mode, parameter, selector clause - all of it must exist in
the game's or a mod's files before it goes into yours. No exceptions, also when "it is
obvious".

```bash
grep -rhoE '\{"[a-z_]+"' <script file> | sort | uniq -c | sort -rn   # which actions exist
grep -rhoE '\{mode [a-z_]+\}' <files>                                 # which modes
grep -rhoE '\{spawn "[^"]+"[^{}]*' <.inc files>                       # what spawn accepts
grep -rhoE '\{"[0-9]+\.[a-z_]+"' <files>                              # which condition terms
perl <goh-tools>/tools/context.pl <name>                              # where a name may be used
```

If something is in no real file - **it probably does not exist**. Example: the condition
`{"N.time"}` looks natural and does not exist. An immediate trigger is an empty
`{condition}`, and a delay goes through `{"delay"}` among the actions.

## Things that crash the game

| | |
|---|---|
| `{spawn "X"}` with no `.def` entity | `can't spawn entity X` -> null -> **crash** |
| a `squad_vehicleN` macro with fewer than N `crewN` parameters | an unsubstituted `%crew8` is used as a breed name -> **crash** |
| a `.ext`/`.def` key the game never uses (e.g. `TravelAltitude`) | crash while loading the campaign |
| a reference to a missing breed/tag in a selector | usually silence, sometimes a crash |

An entity is **not** the same as a behaviour block. A `{"name"}` block in
`set/interaction_entity/*.inc` attaches behaviour to an **existing** entity; it creates
nothing by itself. The smallest entity is 30 bytes:

```
{game_entity
	{Skeleton}
}
```

Three separate things that get mixed up most often:
- **entity** - a `.def` in the `entity/*` paks, this is what `{spawn}` creates
- **breed** - `set/breed/mp/<nation>/<period>/<name>.set`, defines a soldier (skin,
  equipment, tags). `{spawn}` in an entity script **does not create people from a breed** -
  it stays silent. People are created only through the unit purchase path.
- **interaction block** - behaviour attached to an entity by name

## Before you start the game

```bash
perl <goh-tools>/tools/preflight.pl            # the mod configured in goh-tools.conf
perl <goh-tools>/tools/check-file.pl <file>    # one file: braces, glued }{"name" lines
perl <goh-tools>/tools/check-keys.pl <file>    # .ext/.def keys against the game corpus
```

Preflight checks braces, unsubstituted macros, macro arity, missing entities, action and
term names against the dictionary from the binary, data-file keys, line endings and
whether the game is running. Without the repo, check by hand at least: balanced `{}` and
`()`, no `%param` in unit files, every name in `{spawn}` has a `.def`.

## Testing

**Mods mount once, when the game process starts.** Changing files needs a restart -
going back to the menu is not enough.

**`game.log` is wiped at every start.** After a failed attempt: copy the log first
(`tools/report.pl` archives it), only then start again.

**One variable per test.** If the test is about altitude, remove everything else from it.

**Prove the code runs before debugging what it does** - paste a probe from
`snippets/probes.inc`; silence in the log does not tell success from failure.

**When three attempts in a row miss - stop guessing and measure.** Build a test that
shows all variants at once: four objects, each with a different parameter, spaced in
time. One run, one unambiguous answer. The mission editor lab (`tools/lab.pl`) makes a
run take seconds instead of minutes.

## Reading game.log

| line | meaning |
|---|---|
| `can't spawn entity X` | no `.def`, a crash is coming |
| `Remap actor_id X to N` | the entity was created correctly - **look for this as confirmation** |
| `***** Exception *****` | full stack, the subsystem name at the bottom |
| `no breed found` + `Undefined skin "skeleton"` | noise, hundreds at every mission start |
| `not registerd in unit manager` | a dangling reference, usually harmless |

Parse errors (`unexpected token` with file, line and the `<<` token) go to
`log/minidumps/*.crash.mdmp.log`, **not** to game.log.

**Silence is not success.** Successful spawns log nothing. No error means only that
there was no error.

## Binary analysis

When the syntax cannot be found in files because it is an enum or a table in code:

```bash
perl <goh-tools>/pe/dictionary.pl <exe> gen data/dictionary   # every registry: actions, terms, enums
perl <goh-tools>/pe/harness.pl <exe> str  <regex>    # strings - action and term names usually live here
perl <goh-tools>/pe/harness.pl <exe> fn   <rva>      # which function contains an address (.pdata bounds)
perl <goh-tools>/pe/harness.pl <exe> near <rva>      # neighbouring strings -> the .cpp file name
perl <goh-tools>/pe/harness.pl <exe> xref <regex>    # who references a string
```

The binary has RTTI (~2900 classes with namespaces), `.pdata` with the bounds of
~85 000 functions and ~540 `.cpp` file names in assertion messages. No PDB symbols.

**Offsets do not carry over between builds** - the game updates every few weeks.

## Patches for co-op

Co-op needs **bit-for-bit identical** files on both machines.

Patch files are modified copies of the mod author's files. Without a recorded starting
point you cannot tell your change from their content - and that is how "stale
overrides" happen, quietly reverting the author's fixes.

```bash
perl <goh-tools>/tools/snapshot-upstream.pl    # copies the original versions out of the paks
diff -r upstream resource                      # exactly your own delta
```

After a game or mod update **compute the deltas first, copy afterwards**. In one update
the author had fixed 140 of 158 things himself.

**Copying a new package does not delete old files** - a classic source of desyncs.

## Technical details

- `.pak` files are plain ZIP archives; `GOH::Pak` (lib/) reads them without unzip
- some engine files need **CRLF** - check with `file` before and after editing
- for multi-line edits use `perl -0777 -pi -e`; beware of `\r` in `printf`
- keep experiments out of the release version of a patch
- commit before an experiment, roll back with `git checkout`
