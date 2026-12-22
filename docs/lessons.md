# Lessons from GEM2 modding

Written after a session in which adding a paratrooper-drop order took a dozen attempts,
two crashes and a few lost battles. Almost every failure had the same cause.

---

## 1. Do not infer syntax by analogy. Check it in a real file.

This is the one lesson the rest follows from.

Every mistake that day was invented syntax, never a bad idea:

| what was assumed | how it really is |
|---|---|
| a condition `{"1.time"} {time 5}` | **does not exist** - an immediate trigger is an empty `{condition}`, a delay goes through `{"delay"}` among the actions |
| `offset X Y Z`, where Z is the height | **all three move horizontally** |
| `{mode passengers}` will unload the crew | crew and passengers are separate things - you need `{mode crew}` |
| a loose file in `set/breed/` overrides the folder | **it does not** - the mod itself has 6 loose files in `set/target` next to 17 in the pak |
| an entity name works like a tag in a selector | it works for `conquest_spawn_helper`, **it did not** for `c47_d` |

The pattern: every time the real file was read first, it worked on the first attempt -
entity stubs, the plane's cost entry, `vehicle()` in a purchase. Every time it was
guessed, it had to be rolled back.

```bash
grep -rhoE '\{spawn "[^"]+"[^{}]*' <folder with game files>   # what spawn really accepts
grep -rhoE '\{mode [a-z_]+\}' <mission scripts>               # which modes exist
perl tools/context.pl <name>                                   # where a name is used, per file type
```

## 2. Measure, do not infer

When three attempts in a row failed to find which `offset` value is the height, the
answer was not a fourth guess but an **experiment**: four canopies, each offset on a
different axis, three seconds apart. One run, one unambiguous answer.

One variable per test. If the test is about height, remove the soldiers from it.

## 3. The engine either stays silent or crashes the game. Nothing in between.

```
{spawn "mp/ger/mid/fallsch_para_drop"}   -> silence, nothing in the log, nothing happens
{spawn "conquest_paradrop_ger"}          -> can't spawn entity -> null -> CRASH
```

A missing entity is a crash, because the engine **does not check the result of a
spawn**. The same pattern was behind an earlier crash in `Entity::Load`.

In practice: before you use a name in `{spawn}`, make sure it exists as a `.def`.
A stub is enough, 30 bytes:

```
{game_entity
	{Skeleton}
}
```
in `entity/service/damage/artillery_barrage/<name>.def`.

## 4. Entity, breed and interaction block are three different things

The most expensive misunderstanding of the day.

- **entity** - a `.def` in the `entity/*` paks, this is what `{spawn}` creates
- **breed** - `set/breed/mp/<nation>/<period>/<name>.set`, defines a soldier: skin,
  equipment, tags. `{spawn}` **does not create people from a breed** - it stays silent.
  People are created only through the purchase path.
- **interaction block** - `{"name"}` in `set/interaction_entity/*.inc`, attaches
  behaviour to an existing entity. By itself it creates nothing.

A breed can carry tags (`{tags "soldier eject"}`), and that is a clean way to get a
handle for a selector without catching other people's units.

## 5. Macros need the full set of parameters

`squad_vehicleN` has exactly N `crewN` slots. Passing seven to `squad_vehicle10` sent a
literal `%crew8` to the engine as a breed name:

```
> gui2:lre:spawn(mp/ger/mid/%crew8)
EXCEPTION_ACCESS_VIOLATION read at 0x00000000
```

After every edit of a purchase entry: `grep -c '%crew' <file>` must give **0**
(`tools/preflight.pl` checks it).

## 6. Offsets do not carry over between builds

A crash at `0x721fda` in one build lands in a completely different function in the
next. The game updates every few weeks. That is why the harness computes function
bounds from `.pdata` on every run instead of keeping saved addresses.

## 7. Keep the release away from experiments

The co-op patch (19 files) and the experiment files sat next to each other in the same
mod, but **never crossed**. Thanks to that, two crashes and a dozen failed attempts never
touched what was actually being played.

After every change: files in the mod minus files in the package = only experiments
(`tools/preflight.pl`, section "mod vs release package").

## 8. The log is wiped when the game starts

`Documents\My Games\gates of hell\log\game.log` is overwritten at **every** start. After a
failed attempt: copy the log first, only then start again.

Mods mount once, about 6 seconds after the process starts (`Mod: activate`). Changing mod
files **needs a game restart** - going back to the menu is not enough.

## 9. What to look for in the log

| line | meaning |
|---|---|
| `can't spawn entity X` | no `.def` - a crash is coming |
| `no breed found` + `Undefined skin "skeleton"` | **noise, not your fault** - ~280 of them at every mission start |
| `not registerd in unit manager` | a dangling reference, usually harmless |
| `Remap actor_id X to N` | the entity was created correctly - **look for this to confirm success** |
| `***** Exception *****` | the full stack with the function name at the bottom, e.g. `scene:quant:vehicle:buq` |

## 10. Silence in the log is not success

Successful spawns log nothing. No error means only that there was no error - not that
something worked. Look for confirmation in `Remap actor_id`, on screen, or with a probe
from `snippets/probes.inc`.
