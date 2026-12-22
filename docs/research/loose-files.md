# Loose files: adding or replacing - what is known and what still needs measuring

*Research notes from a co-op patch that ships loose files on top of a large Workshop mod.
Question 1 of [what-can-be-changed.md](what-can-be-changed.md). Half of it turned out to
be settled by data already on disk - that comes first, then a test for the rest.*

---

## 1. What the corpus settles (without starting the game)

### A loose file does **not hide the folder**. Merging goes by path.

In `set/target` the mod's pak has 17 files, and 6 loose ones lie next to them - and **the
other 11 from the pak still work**. If a loose file hid the folder, the game would have
no hit tables for soldiers (`human.inc` is only in the pak) and it would show in the
first minute of a battle.

Conclusion: the VFS merges layers **per path**, not per folder. A loose file wins for
its own path and leaves its neighbours alone.

### A new path **works** - two independent proofs

1. **Entity stubs from the paratrooper experiment.**
   `entity/service/damage/artillery_barrage/conquest_paradrop_*.def` exist in no game
   pak, lie loose in the mod folder, and `{spawn}` finds them (before they were added
   there was `can't spawn entity` and a crash).
2. **The "Panzergrenadier" mod (Workshop 3495417827).** Of its 1265 loose `set/breed`
   files **360 have no counterpart in any game pak** - purely new paths, e.g.
   `set/breed/mp/eng/late/para_piat.set`.

### But "adding to a folder" is not a mechanism that exists at all

The engine does not scan folders to build a list. It takes resources **by name or path,
from a file that names them**. The same mod shows it plainly - a new breed becomes a
purchasable unit only because it is written on a list:

```
set/multiplayer/units/conquest/inf_eng.set:525
{"mp/eng/late/para_piat"   ("inf_tier4" side(eng) lvl() r(9) rm(99) cost(60.0))}
```

So the mod ships **both**: 360 new breeds **and** replaced list files in
`set/multiplayer/units/`. Likewise `set/breed/<nation>/<period>/` has no index file at
all - 462 `.set` files and `ability.inc`, nothing enumerating them. Likewise
`set/dynamic_campaign.set` keeps an explicit list `{GameModes "campaign_capture_the_flag"}`.

**So the answer is: you can add, but always with two files - the new resource and a
replaced file that names it.** And the second one is a full copy of someone else's file,
with the whole maintenance cost described in [../maintaining-a-patch.md](../maintaining-a-patch.md).

---

## 2. What remains to be measured

| # | question | why it matters |
|---|---|---|
| **P1** | Is there a folder the engine **enumerates** (rather than reading by path)? Best candidates: the entity list in the editor and the map list. | If so, adding there is free - no list replacement |
| **P2** | Does a loose file with a pak's path **replace it entirely**, or is the content merged? | This is the big one: if it merges, a patch stops carrying 19 full files |
| **P3** | Can a loose file `(include)` the pak's version under **the same path**? | If so, "appending" would be free: include the original + your lines |

P2 matters most. "Replace entirely" is assumed because that is how everyone behaves, but
it **has never been checked** - 229 changed lines are carried in 19 full files on the
strength of an assumption.

The Best Way documentation for the next engine version says *a package can override a
file entirely **or add to it*** - exactly what is unknown about this build. That is not
proof (another engine, see [../documentation-sources.md](../documentation-sources.md)),
but a reason to check rather than guess.

---

## 3. The test - one run, four probes

All of it in the lab ([../testing.md](../testing.md)), in the **normal configuration with
the mod enabled**. No second player and no co-op needed.

### Setup - and why not in a separate mod

The first version of this test lived in a clean mod `mods/lab_vfs`. It was dropped
because it would answer a different question. The patch is **loose files in the mod's
folder, on top of its paks**, and the mod ships its own `units_ger.set` (its
`gamelogic.pak` has 10 423 `set/` files). A clean mod says how the VFS behaves in
general; the mod's folder says how the patch behaves - and that is the question asked.

So the probes go where the experiments always live: `<workshop>/<mod id>/resource/`.
**They are not part of the package** - `preflight.pl` lists them as "files outside the
package", and they are removed after the test.

The cost: if the result is "file ignored", it will not be clear at once whether that is
the VFS layers or something the mod does. Only then go back to a clean mod as a control.

### Probe A - a new path that something calls (positive control)

```
resource/entity/service/damage/artillery_barrage/lab_vfs_a.def
    {game_entity {Skeleton}}
```
The mission places it with `{Entity "lab_vfs_a" ...}`, and a trigger checks with a
selector whether the entity is on the map, sending two men to waypoint **900101** (it is)
or **900102** (it is not). Read from `game.log`.

- **Expected:** the spawn goes through, no `can't spawn entity lab_vfs_a` in the log.
- **Why:** a control that the mod mounts at all and that probe B measures what it should.
  If A fails, the rest of the run is worthless.

### Probe B - is a pak folder enumerated (P1)

```
resource/map/multi/dcg_d_uran/lab_vfs.mi
```

The mission file itself is the probe. The folder `multi/dcg_d_uran/` exists **in two
paks** (the game's `resource/map/multi.pak` and the mod's `multi.pak`, which has a `.mi`
and an `.info` there), and this file lies next to them, loose. In the editor: **mission
title -> Load other mission -> `multi` -> `dcg_d_uran`**.

- **`lab_vfs` is on the list** -> the folder is enumerated, a loose file adds itself.
- **It is not** -> folders are not enumerated; a resource without an entry in some file
  does not exist. The expected outcome.
- If it is not there, **type the path by hand into the `File:` field**
  (`/map/multi/dcg_d_uran/lab_vfs.mi`). It loads -> the engine resolves the path, it just
  does not enumerate the folder. Two different answers worth telling apart.

Spare: `lab_vfs_b.def` lies in `entity/service/damage/artillery_barrage/` and nobody calls
it - in case the same has to be checked for the entity folder.

### Probe C - replace vs merge (P2) - the most important one

```
resource/set/multiplayer/units/conquest/units_ger.set
```

The original is **the mod's version** (1625 lines, dozens of units). The probe file has
one entry, cut out of it by a script - not retyped - with one deliberate change:

```
("squad_with6types_conquest" side(ger) period(early) min_stage(1) max_stage(9)
 name(squad_regular_early_con)  c1(nco:1) c2(nco_asst:1) c3(rifleman_1:2)
 c4(rifleman_2:13) c5(mg_26t:1) c6(mg_asst_26t:2))      ; the mod has rifleman_2:3
```

The squad grows from 10 men to 20 (and gets dearer by as much, since a squad's price is
the sum of its soldiers). Enter a Conquest battle, German side, infantry tab:

- **only this one squad, 20 men** -> **whole-file replacement**. Confirms the practice and
  closes the topic: keep shipping full files.
- **the full list, this squad has 20 men** -> **merging**. Then a 19-full-file package
  shrinks to 19 stubs of a few lines each, and the three-way merge on updates goes away -
  the biggest process change there could be.
- **the full list, this squad has 10 men** -> **file ignored**: include containment
  applies to `set/` too, meaning some overrides never worked.

The third reading exists so that "ignored" does not look identical to "merged" - without
changing the squad size they could not be told apart.

### Probe D - `(include)` of itself (P3), **last and separate**

```
resource/set/target/tank_light.inc
    (include "/set/target/tank_light.inc")
    ; + one line of your own
```

- **Three possible results:** (a) it works and appending is free, (b) a parse error in
  `log/minidumps/*.crash.mdmp.log`, (c) **recursion and a frozen game**.
- That is why this probe goes **last, in a separate start**, after copying the log from
  probes A-C. If the game freezes - kill the process; that is a result too.

### Procedure

```
1. perl tools/lab.pl start --mods mod_<id>        (only the mod; --mods rewrites the
                                                   {mods} block in options.set)
2. editor: map multi/dcg_d_uran
3. mission title -> Load other mission -> multi -> dcg_d_uran   <- PROBE B
4. load lab_vfs -> START -> timer on the HUD -> Stop after ~5 s  <- PROBE A (log)
5. perl tools/lab.pl result                       (probes from the log since the marker)
6. game: a Conquest battle, German side, infantry tab           <- PROBE C
7. COPY game.log  (it is wiped at the next start!)
8. only now add probe D and start again
```

`lab.pl mods <list>` sets the active mods without starting anything. Both commands refuse
to work while the game runs - it writes `options.set` on exit and would overwrite the
change.

What to look for in the log: `can't spawn entity` (probe A - failure), `Remap actor_id`
(probe A - success), `unexpected token` in the minidumps (probe D).

### What this test does **not** settle

Nothing about co-op - all of this happens on one machine. Whether the game compares
files between players stays open and needs a second person.

---

## 4. What follows regardless of the result

One thing is already certain and worth putting into practice: **every "addition" is two
files - the resource and the list that names it.** If you plan to add anything (a unit,
a breed, an entity), count the cost from the start as replacing the list file, with a
merge on every mod and game update.
