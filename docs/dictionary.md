# The GEM2 script syntax dictionary

Extracted from `call_to_arms.exe`, not from documentation - there is none for this. It was
built after a series of failures on a paratrooper drop where every mistake came from
invented syntax, not from a bad idea.

```bash
perl bin/goh dictionary          # = perl pe/dictionary.pl "<game>/binaries/x64/call_to_arms.exe" gen data/dictionary
perl tools/check-dictionary.pl data/dictionary/tables.txt <folder with game files>
```

The output is written to `data/dictionary/` on your machine and is **not part of this
repository**: it is derived from the game binary, and it is only valid for the build named
in its header. The game updates every few weeks - regenerate after an update, do not edit.

| file | contents |
|---|---|
| `tables.txt` | registries: action/term -> C++ class -> **context** -> accepted parameters |
| `enums.txt` | NULL-terminated name tables (the values for `{mode ...}`, `{state ...}` etc.) |

On the build this was developed against: 110 registries with 738 names, 76 enum tables.

`tables.txt` looks like this - a header per registry (address, the source module the code
lives in, entry count), then one line per name:

```
=== 0x01b2c3d0  eHelperCommand.cpp                 entries: 79
  spawn                            Helper::eCmd_spawn                     trigger    entity waypoint disable_random_spawn_position in_camera
```

### The `context` column

It says **in which file** a name may be used. The tables in `.rdata` mix at least four
kinds of names and the name alone settles nothing.

| value | meaning |
|---|---|
| `trigger` | a command in `{actions}` of a mission or `dcg_script.inc` |
| `condition` | a condition term (`Helper::eTerm_*`) |
| `entity` | an entity-script action in `set/interaction_entity/*.inc` |
| `order` | an internal engine order, not script syntax |
| `interface` | a UI action |
| `data?` | **probably** a data-file key - the question mark is deliberate |
| `foreign` | Lua, Xerces, allocators - not GEM2 syntax |
| `?` | undecided |

The context is derived from the C++ class and the source file the string lives in. It
**narrows the list of candidates, it is not proof** - `TravelAltitude` from the
`airborne` chassis table looked like a `.ext` key, and written into a `.ext` it crashed
the game.

Proof comes only from an occurrence in a real file of the same type:

```bash
perl tools/context.pl <name>
```

> **Not everything in it is GEM2.** 18 registries with module `?` (228 names) are the Lua
> standard library (`io`, `os`, `string`, `bit32`) and the Xerces XML parser. The engine's
> own registries are **about 270 names**: condition terms (`Helper::eTerm_*`), trigger
> actions (`Helper::*`) and entity-script actions (`Interaction::*`). Reading `tables.txt`
> as one flat set covers non-existent names with foreign ones - `os.time` let an invented
> term `{"1.time"}` through. Compare by C++ class, not by the mere presence of a name;
> `lib/GOH/Script.pm` spells it out in `%REGISTRIES`.

---

## How it was extracted

The engine keeps its registries as arrays of pairs `{ const char* name, Object* (*factory)() }`
in `.data`. A name has **no** reference in the code - it sits only as a pointer in the
table - so `harness.pl xref <name>` will not find it. You have to look for a QWORD holding
its address in the data sections.

From there the chain is mechanical:

```
pair table -> factory -> LEA of the vtable -> RTTI before the vtable -> class name
           -> virtual methods -> strings in them = accepted parameters
```

RTTI gives names like `Helper::eCmd_spawn`, `Interaction::eAction_Spawn`,
`Helper::eTerm_near`. The build has no symbols - the exception table and RTTI are
enough. Details and the two harness bugs this uncovered: [binary-analysis.md](binary-analysis.md).

---

## 1. Actions and their parameters

Two separate worlds, the easiest to confuse.

### Mission scripts (`.mi`) - 79 commands

In `{triggers}{"name"}{actions}`, the name **in quotes**. The full list is in
`tables.txt` under the modules `eHelperCommand*.cpp` and `eHelperThreadStatement.cpp`.

```
spawn              Helper::eCmd_spawn       entity waypoint disable_random_spawn_position in_camera
waypoint           Helper::eCmd_waypoint    action type direction clone make_squad name_squad copy_squad approach
task               Helper::eCmd_task        name state
event              Helper::eCmd_event       event mode delay
trigger            Helper::eCmd_trigger     on off name
set_i              Helper::eCmd_set_i       var op value
delay              Helper::Thread::eStatementDelay   time
```

Commands shown as `Helper::eGameEntityCommand` with the parameters `selector command` are
a shared wrapper - the name is real, but their own parameters cannot be extracted this
way, because a sub-command parses them. This affects `emit`, `effect`, `animate`, `board`,
`inventory`, `throw_off` among others.

### Entity scripts (`.inc`, `.set`) - 196 actions and predicates

In `{"block"}{on ...}`, the name as a **bare token**. Modules `eIA_*.cpp`:

| module | count | what |
|---|---|---|
| `eIA_If.cpp` | 82 | `{if ...}` and every condition predicate |
| `eIA_Actor.cpp` | 42 | actions on a soldier and a crew |
| `eIA_GameEntity.cpp` | 35 | actions on an entity |
| `eIA_Skeleton.cpp` | 19 | bones, animation |
| `eIA_Generic.cpp` | 18 | `log set delay call spawn delete ...` |

---

## 2. Condition terms - 23, and `time` is not one of them

The syntax is `{"N.term"}` in `{condition}{terms}`. Full parameters in `tables.txt`.

```
altitude   arrival  camera   cmp_i      crew     difficulty  entities  event
inventory  linked   mined    mission_option      mod         near      rand
reinforcements_score          see_actors          see_enemy   side
signal     task     trigger  waypoint_canmove
```

The 479 mission files in the paks use 17 of them. Six exist but no game mission calls
them: `arrival`, `mined`, `mod`, `rand`, `side`, `waypoint_canmove`.

**`{"1.time"}` does not exist** - it never did. An immediate trigger is an empty
`{condition}`, and a delay goes through the action `{"delay" {time N}}`
(`Helper::Thread::eStatementDelay`).

The altitude term exists and looks like this (from a DLC mission):

```
{"4.altitude"
    {selector {tag enemy} {zone "arty_6"} {type human} {state "not dead"}}
    {altitude {op "<<"} {value 15} {absolute 0}}
}
```

---

## 3. Selectors - two engines, not one

`{selector}` reads `{source ...}` first, and that switches the whole set of clauses:

| `{source ...}` | engine | shape |
|---|---|---|
| `standart` (default) | `eHelperSelectionEngineStd` | a flat list of clauses |
| `advanced` | the same module, other classes | `{group {include ...}{select ...}{exclude ...}}` |

Clauses read directly by the main `standart` parser (`dictionary.pl fn` on it): `amount`
`entities` `mids` `tag` `zone` `player` `user_player` `relation` `type` `state`. Plus `sort`
from a separate function of the same module, and `source` + `ignore_captured_by_user`,
which `eHelperCondition.cpp` parses before the engine is chosen.

The rest of `eHelperSelectionEngineStd.cpp` (`dictionary.pl module`) adds the predicate
classes used in `advanced` mode: `include` `exclude` `select` `cover` `team` `order`
`with_item` `entity_stuff` `movement_type` `broken_components` `destroyed_components`
`name` `id` `from_entities` `using` `existance` `in_squad` `masks` `zone_ex`
`inventory_items`.

In mission files `prop`, `item`, `min`, `squad`, `wpid` and `discovered` also appear
inside `{selector}`. Each has its string and its parser in the binary, but in another
module (`eHelperCondition.cpp`, `eHelperEvent.cpp`, `eHelperCommand*.cpp`) - module
attribution is a hint here, not a certainty.

**There is no range in a selector.** No clause filters by distance - a selector picks
entities, and distance is computed only by terms: `near` (`distance`, `near_to`,
`high_precision`) and `see_actors` (`distance`, `min`, `max`, `meters`, `detection`).

All 36 clause names used in the 479 mission files were checked one by one in the binary;
each has its string and its parser there.

---

## 4. `spawn` - also two, with different parameters

### `{spawn}` in an entity script - `Interaction::eAction_Spawn`

```
offset   local_offset   local   scale   volume   texmod   terrain_texmod
no_normal   inv_normal   no_position   dir_velocity   constrain_after_dir
random_position   random_orientation
```

`impulse` **is not a spawn parameter** - it is a separate action
`Interaction::eAction_Impulse` with its own set: `up dir cx cy cz fx fy fz forward
rnd_dir no_position com`. The names `cx cy cz fx fy fz` suggest that this, not `offset`,
is where the vector control lives.

What the dictionary does not settle: **what the three numbers of `offset` mean**. The
binary says the parameter exists and is accepted - not which axis is vertical. That
stays a measurement ([testing.md](testing.md)), and the measurement showed all three
move horizontally.

### `{"spawn"}` in a mission script - `Helper::eCmd_spawn`

```
entity   waypoint   disable_random_spawn_position   in_camera
```

A different set, a different class. The parameters of one do not work in the other.

### `{mode ...}`

There is no single `mode` enum. Every command has its own; `enums.txt` ties them to
classes:

| enum | owner |
|---|---|
| `all` `passengers` `crew` | `emit` (`eHelperCommandActorOrder.cpp`) |
| `reset` `set` `toggle` | `Helper::eCmd_event` |
| `show` `hide` `complete` `fail` | `Helper::eCmd_task` |
| `best` `random` `density` | `eHelperCommandActorOrder.cpp` |
| `-` `force` `teleport` `teleport & rotate` `safe teleport` `safe teleport & rotate` | `eHelperCommandWaypoint.cpp` |
| `game` `narrator` `interface` | `Helper::eCmd_music` |

Crew and passengers are two different values in `emit` and two different sub-selectors -
`{crew ...}` picks the people, `{emit {mode crew}}` says whom to unload:

```
{"emit"
    {selector {tag convoy2} {player "2"} {type vehicle} {state inhabited}}
    {crew {ignore_captured_by_user 0}}
    {emit {mode passengers}}
}
```

---

## Verification

```
perl tools/check-dictionary.pl data/dictionary/tables.txt <corpus>
```

Corpus: 479 mission files (214 MB) from `map/single.pak`, `map/multi.pak`, `dlc1`...`dlc5`,
`_dlc7` and 50 interaction files from `gamelogic.pak`.

```
TRIGGER ACTIONS (.mi)              - used: 62, not in the dictionary: 0
CONDITION TERMS (.mi)              - used: 17, not in the dictionary: 0
ENTITY SCRIPT ACTIONS (.inc/.set)  - used: 97, not in the dictionary: 0
confirmed in game files            - 164 of 272 names in GEM2 registries
```

Every section is checked against **its own** registry, not against the whole file -
otherwise `os.time` from the Lua tables covers the non-existent term `{"1.time"}`.

Zero names used outside the dictionary. The other side - 108 registry names no game
mission calls - **is not an error**: the engine knows more than the campaign needed.

The check is not a regex. `{"name"}` in a `.mi` is a trigger action in one place and a
unit name in a DLC registry in another - the script parses the `{}` tree and looks at the
path.

---

## What this method cannot give you

- **Semantics.** The dictionary says a parameter exists and what it is called. Not what
  it does or in which units. That is still measurement.
- **Parameters behind a shared wrapper.** `Helper::eGameEntityCommand` handles a dozen
  commands; their own parameters are parsed by sub-commands this method does not reach.
- **Exact attribution to a `.cpp` file.** The module is guessed from the nearest
  assertion string, and assertions from headers (`eReferenced.h`) are inlined everywhere
  and spoil the neighbourhood. The module name is a hint, not a certainty.
- **Registries that are not pair tables.** The predicates of `advanced` mode keep their
  name inside a virtual method of the class, not in a table - for those use `module` and
  the corpus, not `gen`.
