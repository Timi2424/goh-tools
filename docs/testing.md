# The testing loop

There are two loops. Choosing between them is the most important decision of the
working day.

| | lab (mission editor) | Conquest |
|---|---|---|
| one run | **target: under a minute** | several minutes |
| what you do | Reload, Start | restart the game, enter a battle, buy units |
| game speed | **10x ... 0.1x** | 1x |
| what you can test | triggers, entity scripts, ownership, physics | the same + economy and the shop |

Retrospective of the paratrooper-drop work: **about thirty Conquest runs, a dozen bits
of information, several hours.** No amount of engine knowledge makes up for that - you
have to shorten the loop, not guess better.

---

## The lab

Maps that are not packed in a pak are read straight from disk - for example the test
maps some Workshop mods ship loose (`map/testing_ground/`,
`map/testing_ground_800x800/`). A `.mi` mission there is read from the file, and its
triggers live in the file itself. No mod pak to rebuild, no `dcg_script.inc`, no buying
units.

### The tool: `tools/lab.pl`

```bash
perl tools/lab.pl start [--mods <list>]   # checks + install missions + mods + marker + launch the editor
perl tools/lab.pl reload                  # checks + install + a new marker
perl tools/lab.pl result                  # what happened since the marker: probes, crash, screenshots
perl tools/lab.pl status                  # editor / game / Steam, marker time
perl tools/lab.pl stop                    # close the editor like the X button (it may ask to save)
```

Configure it in `goh-tools.conf`: `lab_dir` (your lab missions), `lab_install` (the
script that checks and copies them into place - it should run `tools/check-file.pl`
and copy nothing on an error), `lab_map`/`lab_mission` for the on-screen instructions,
and optionally `probe_codes` (see [Reading numbers](#the-timer-and-the-waypoint-as-a-display)).

**Division of labour.** The assistant edits the mission and reads the results, the
human clicks in the editor. The tool does not drive the game: there is nothing to
click windows with, and taking screenshots from PowerShell is (rightly) blocked by
Windows Defender.

One run:

```
assistant:  a fix  ->  lab.pl reload
human:      mission title -> Reload -> Start;  PrintScreen at the interesting moment
assistant:  lab.pl result  ->  probes from the log, crash, screenshot paths
```

The game takes the screenshots itself (PrintScreen -> `screenshots/`), so the DirectX
image always comes out right, and whoever is watching picks the moment. `result` lists
the screenshots taken since the marker.

**The marker** is the size of `game.log` and the time at `reload`. `result` reads only
what came after, so runs do not mix. It warns when the log has not changed ("was Start
really clicked?").

The first time in a session, after `start`:

1. mods: `lab.pl result` / the log shows what is mounted
2. open the map (the editor remembers the last one)
3. **F3** - mission editor (**F2** is the map editor, **F1** hides the panel)
4. the mission title at the top of the panel -> **Load other mission** -> your mission
5. **START** - the green button in the **top left corner** (the manual says "bottom
   right", this build differs)

After that: **Stop -> Reload -> START**. No game restart.

### Trap: the editor's copy of the mission

After Stop the editor restores **its own copy** of the mission
(`profiles/<id>/editor_last_mission.scn`, saved at Start), not the file on disk.
**Without Reload your changes on disk do not get in** - and the probes still hit, only
from the old version, so the result looks right. `lab.pl result` recognizes the source
from the path in the engine's messages and says plainly whether the run came from the
file or from the copy. Reload reads the file (`Reloading mission ...`, then entries from
`/map/.../<mission>.mi`).

### What the lab has taught so far

- `Enter game mode as user 255` - the human in the editor is player **255**
- the engine rejects `{player "255"}` in a selector: `value "255" is invalid for enum`
  (file and line in the log, the mission keeps running - the "value outside the enum" probe)
- **`{Player N}` in a `.mi` == `{player "N"}` in a selector** - reading the owner works
  (`Waypoint 900001 not found` -> player 1)
- a timer is a poor number display: it counts down, `11` is gone after 11 s. A read-out
  through the number of a non-existent waypoint goes to the log and does not run away
- `Local string not found` for a timer title is logged at **load** time, for all timers
  at once - it proves the file arrived, not that the trigger ran

In the *view* editor (key `1`) there is **game speed control** and **Diplomacy** -
relations between sides. A drop that takes half a minute can be watched in three seconds.

Editor details: [mission-editor.md](mission-editor.md).

**What the lab cannot replace:** the shop, the economy and co-op behaviour. What concerns
purchases and the second player still has to be checked in Conquest - but only once the
mechanism already works.

---

## First prove that the code reaches the engine

**Six runs went into debugging behaviour in a file the game was not reading.** Nothing
in the log showed it, because silence in the log does not tell success from failure - a
successful spawn, emit or owner change writes nothing.

Before you debug *why it does something other than what you want*, check that it runs
at all.

| probe | effect | when |
|---|---|---|
| a deliberately wrong key | load path, file, line number, the token marked `<<` | parsing |
| `{waypoint "999999"}` | `Waypoint 999999 not found` | game time, log |
| a non-existent bone in `{spawn}` | `Bone X not found in Y` - **unverified** | game time, log |
| `{"timer" {time N}}` | a number on the HUD | game time, screen |

Ready-made blocks to paste: **[`snippets/probes.inc`](../snippets/probes.inc)**.

### Two traps that cost us

**A probe must not depend on the thing under test.** Two beacons had the selector
`{tag c47_d}`. When the tag did not match they stayed silent - and proved nothing. If
you are testing a tag, the probe must not use it.

**The parse error message does NOT go to `game.log`.** It sits in
`Documents/My Games/gates of hell/log/minidumps/*.crash.mdmp.log`. The strongest probe
there is stayed out of the report for a long time. `tools/report.pl` reads both files
and has a separate **PROBES** section.

### The timer and the waypoint as a display

`{"timer"}` shows a number, so a `switch` over the variants returns a **value**, not a
single bit. That is how you read the owner number of an entity: 11 = player 1,
22 = player 2, 99 = nobody's. One run instead of eight.

The same with a waypoint number: `Waypoint PPNNNN not found` in the log, where `PP` says
what is being measured and `NNNN` is the value. `lab.pl result` decodes these lines with
a table you provide (`probe_codes`, see `examples/hf-coop/probe-codes.tsv`).

---

## The check before launching

```bash
perl tools/preflight.pl
```

It ends with the verdict `>>> good to test` or `>>> DO NOT LAUNCH`.

| check | why |
|---|---|
| braces `{}` and depth | a typo silently breaks parsing of the whole file |
| parentheses `()` | only a **warning** - the game itself has `t()))` in `units/early/units_eng.set` and loads it |
| **glued line `}{"name"`** | **balances fine, the parser swallows the whole block** |
| non-ASCII characters | only a warning - the game has them in `textures.set` |
| unsubstituted `%param` | a literal `%crew8` went out as a unit name and **crashed the game** |
| `squad_vehicleN` arity | a 10-crew macro given seven is the same crash |
| `{spawn "X"}` without an entity | no `.def` -> null -> **crash**, the most common cause |
| action and condition term names | checked against `data/dictionary/tables.txt` from the binary |
| **`.ext` / `.def` keys** | **a key that appears nowhere in the game = error** - the `TravelAltitude` class |
| line endings vs the original | some engine files need CRLF |
| files outside the release package | experiments must not leak into the release |
| is the game running | mods mount at start-up, changes made meanwhile do not get in |

Comments (semicolon to end of line, outside strings) are cut before counting braces -
GEM2 files contain lines like `;//{state`, a comment with an unpaired brace. String
contents too: `"{"` in a string is not a block.

This check lives in **one place** - `GOH::Script::check_text`. Shell scripts call it
through:

```bash
perl tools/check-file.pl <file>...
```

There used to be three copies and they drifted: one let glued lines with a tab through.
Run over ~24k game and mod files: **zero errors**, i.e. zero false alarms on code the
engine accepts.

Two checks have **known false alarms** and report a warning instead of an error: the
entity index can be incomplete, and the line-ending comparison can be fooled. On a
missing-entity warning **check by hand** - it is the one error that guarantees a crash.

---

## May I use this name in this file?

```bash
perl tools/context.pl <name>                 # one name, a fraction of a second
perl tools/check-keys.pl <file.ext|.def>     # every key of a file at once
perl tools/context.pl --refresh              # after a game or mod update
```

The first corpus build takes a few minutes (extracting the text files from the paks + a
name index, ~330 MB). Later builds redo only the paks that changed.

The dictionary from the binary says **what the engine knows**. It does not say **in
which file you may use it**. `TravelAltitude` from the `airborne` chassis table looked
like a `.ext` key - written into a `.ext` it gave `unexpected token (eResource.cpp:102)`
and broke campaign loading.

`context.pl` puts the two side by side: the dictionary entry (C++ class, the `context`
column) plus **the real occurrences in game files, broken down by file type** and by
whether the name stands as a key `{name ...}` or as a block `{"name" ...}`.

```
TravelAltitude  ->  not in the binary, zero occurrences  ->  does not exist
crew_emit       ->  Interaction::eAction_CrewEmit, entity, 53 uses in 9 .inc files
Maxspeed        ->  not in the binary, but 2 uses in .ext  ->  allowed
```

The rule: **an occurrence in a real file of the same type is the only reliable proof
that a name is allowed.** The binary narrows the list of candidates and disproves - if a
name is not in the exe, it does not exist.

### What counts as evidence

| | |
|---|---|
| files from the game paks, DLCs and the configured mods' paks | **yes** |
| loose mod folders you list in `corpus_loose` (e.g. a mod's test maps) | yes, except your own lab missions (`lab_prefix`) |
| **any other loose file in a mod folder** | **no** - that is where your overrides and experiments land |
| comment text | **no** - `;{TravelAltitude 1}` is not a use |

The file with `TravelAltitude` sat loose in the mod. Indexed, it would have "confirmed"
itself.

### Checking a whole file

`check-keys.pl` compares every `{name ...}` key with the index - within the `.ext` +
`.def` family, because a `.def` includes a `.ext` and the same blocks appear in both. It
works on **any** file, not only inside the mod: `TravelAltitude` was born in an
experiment. Preflight does the same for your files in the mod.

On the file that crashed the game, restored from git:

```
MISSING airborne_drop_plane.ext:42  {TravelAltitude}  NOWHERE in the game files
MISSING airborne_drop_plane.ext:43  {MaxAltitude}     NOWHERE in the game files
other   airborne_drop_plane.ext:41  {altitude}        the game only has it as: .mi (key)
```

Of 27 keys, two do not exist. **The engine would have found `MaxAltitude` only on the
next run** - it stops at the first unknown token. `{altitude}` is only a hint: in the
game it appears only in `.mi`, and in the `.ext` it loaded without trouble. On 12 real
`.ext`/`.def` files: zero false "missing".

Another letter case (`maxspeed` -> the game has `Maxspeed`, `MaxSpeed`) is also only a
hint - we do not know whether the engine tells them apart.

---

## An order of work that holds up

1. **Check** - `preflight.pl` must say "good to test"
2. **Probe** - does the code reach the engine at all
3. **One variable per run** - if the test is about height, throw everything else out.
   Changing two things at once broke a working state and took away the reference point.
4. **Or the opposite: all variants at once** - when you do not know which parameter is
   the right one, make one run that shows four variants you can tell apart by their
   effect. Every time it was the most productive half hour.
5. **Read the report**

---

## What the log lines mean

| line | meaning |
|---|---|
| `can't spawn entity X` | no `.def` - a crash is coming |
| `Remap actor_id X to N` | the entity was created correctly - **only while a map loads** |
| `***** Exception *****` | the full stack, the subsystem name at the bottom |
| `unexpected token (eResource.cpp:102)` | **in the crash file, not in game.log** |
| `no breed found` + `Undefined skin "skeleton"` | noise, hundreds at every mission start |
| `not registerd in unit manager` | a dangling reference, usually harmless |

**Silence is not success.** No error means only that there was no error.

---

## A report for someone else

When you work with someone who is not at this computer, the results have to reach them
somehow. Describing from memory loses details, pasting the console is tedious.

```
tools\report.bat          (or: perl tools/report.pl)
```

One command collects everything into `data/report.txt`: game and mod versions, the file
check, your delta, log triage, the **PROBES** section and traces of your entities. It
also archives `game.log` and the newest `*.crash.mdmp.log` into `data/logs/` before the
next game start wipes them.

Then just point at the file.
