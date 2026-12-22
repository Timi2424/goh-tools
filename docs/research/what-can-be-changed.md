# What can be changed - and where the engine says "no"

*Research notes (game builds 1.067/1.068) from a co-op patch for a large Workshop mod: an
inventory of the layers, the co-op balance levers separately, the confirmed engine
blockers separately. A map, not a work plan.*

Sources: the game files, [../documentation-sources.md](../documentation-sources.md),
[lua-layer.md](lua-layer.md), [../lessons.md](../lessons.md).

---

## A. Layers the engine lets you replace

| layer | how many | what it controls | used by the patch |
|---|---:|---|---|
| `set/breed/**` | 5127 files | soldiers: skin, equipment, **tags** (a handle for selectors) | in experiments |
| `set/stuff/**` | 2805 | items, equipment, crate contents | - |
| `set/environment/**` | 609 | weather, time of day, lighting | - |
| `set/multiplayer/**` | 103 | **game modes, armies, price lists, purchase rosters** | - |
| `set/interaction_entity/**` | 52 | behaviour attached to entities (`crew_emit`, constructions) | `fence.inc` |
| `set/target/*.inc`, `ammo.set` | 23 | **hit and penetration tables** | 6 files |
| `set/ability`, `set/registry`, `set/curves`, `set/blow`, `set/vision`, `set/talk` | ~90 | abilities, obstacle registries, curves, explosions, detection, voice lines | `obstacles.reg` |
| `set/dynamic_campaign/**` | 16 | **CP, MP, research, risk, campaign length** | 6 files |
| `set/difficulty/*.dl` | 7 | health multipliers, bleed-out time | - |
| `properties/*.ext` + `.inc` | 44 + 106 | entity classes: soldier, vehicle, tank, tree | `human.ext` |
| `entity/**/*.def` | **17 649** | every entity in the game (vehicles 2442, buildings 6905, skins 3667, equipment 1630) | stubs in experiments |
| maps: `.mi` + `.inc` | 305 in `multi.pak`, +93 in DLCs | **mission scripts: triggers, zones, waypoints, cameras** | `dcg_script.inc` |
| `script/multiplayer/**.lua` | 45 | **the bot: Conquest, waves, purchases, rosters** | none - see [lua-layer.md](lua-layer.md) |
| `interface/*.pak` (xml) | 3 paks | screen and panel layout | one map-point layout file |
| `localizations/<lang>/` | `.po`/`.pot` | texts; the engine merges them into the VFS automatically | - |
| sound, textures, models | `sound.set`, `.dds`, `.ply`/`.mdl`/`.anm` | + the 3ds Max 2011-2020 exporter in `mods/tools/plug-ins` | `sound.set` |
| `mod.info` | 1 | packaging: `{delete}`, `{require}`, `{tags}`, versions, `.pat` | minimal |

**What the proportions say:** everything the patch really does is in the SDL layer
(`set/`, `properties/`, map `.inc`s) plus one interface file. Two big layers stand
untouched: **Lua** (the bot) and **mission scripts in `.mi`** beyond `dcg_script.inc`.

---

## B. Co-op balance - where exactly it lives

These are **four independent levers**. Mixing them in one test = you will not know which
one worked.

### B1. Battle economy - `set/dynamic_campaign/resources_*.set`

Every key is described by a comment in `set/dynamic_campaign/values.set` - ready-made
documentation:

```
{GlobalMaxCP 550}            ; cap on the total CP of all units
{StageCP 60 80 100 120 140}  ; CP per stage; number of entries = number of stages
{SpecialCP 50}               ; the air-strike tab
{EmplacementCP 50}           ; what an engineer builds
{Bots
  {StartMP 1.00 min 99999 attackerMultiplier 1.00}   ; the bot's starting MP
  {FinishMP 1.00 min 99999 attackerMultiplier 1.00}  ; MP growth rate (start->finish in 20 min)
  {CP {Base "0:500"} {RoundMultiplier "0:100"} {AttackMultiplier 1}}
  {DefenseLevel level_1..3 {DefenseBudgetPlayer} {DefenseBudgetAI} {unlock games N progress X}}
}
{PaybackFactor 0.3 0 0 0}    ; how much MP comes back for a loss
{SellFactor 0.5 0 0 0}
{RiskFactor {Low {BotResources 1.0} {BotVeterancy 0}} ... }
```

`DefenseBudgetPlayer` **is multiplied by the number of flags** and grows with campaign
progress (`unlock games 4 progress 0.4`). That is the term that makes a late campaign
hard regardless of difficulty.

### B2. Mode rules - `set/multiplayer/games/campaign_capture_the_flag.set`

The mode of the dynamic campaign's battles:

```
{preparationTime 1200}      ; how long the bot waits before moving when you defend
{impregnableTimeout 10}     ; spawn protection
{scoreFinal 1000}
{friendlyFire 1} {enableBots 1} {randomSpawnPoints 1}
parameters: flag_capture_time=75, flag_release_time=25, flag_capture_factor=0.9,
            points_table_player vs points_table_ai, kill_score_multiplier=0
```

`points_table_*` is the scoring rate separately for the player and the AI - the file has
a conversion table to minutes (0.277 = 60 min, 0.555 = 30 min). **The cleanest knob for
battle length.**

The `{presets}` -> `{bots}` section sets per difficulty `("bot_state" cp() mpStart()
mpFinish() payback())`. In Conquest **all four levels have 1.00/1/1/0.0** - the comment
in the file says plainly "overridden in dynamic campaign difficulty files". So for the
campaign the menu difficulty does nothing here; B1 does.

For comparison `presets/global_parameters/bots_generic.inc` (frontlines, last stand) has
real values: easy `cp 0.80 / unitScore 1.2`, heroic `cp 1.10 / mpFinish 1.75 / payback
4.00 / unitScore 0.5`.

There is also a separate `set/multiplayer/games/cooperative.set` - **not explored yet**.

### B3. Bot decisions - Lua, `modes/conquest/runtime_config.lua`

Described in [lua-layer.md](lua-layer.md). In short: the number and size of waves, the
gaps between waves, a garrison of 7-8 **per flag**, counter-attacks, deltas for
difficulty and risk, and **pressure scaling by CP thresholds**
(`PlayerBattleScalePurchaseCountDelta`) and by the players' CP use (`commitment`).

The only place where "two players" enters the calculation - not through the number of
players directly, but through the CP two players field together.

### B4. Unit toughness - `set/target/*.inc`, `ammo.set`, `properties/human.ext`, `set/difficulty/*.dl`

Hit and penetration tables, and `set/difficulty/multiplayer.dl`:

```
{death_delay_min 90} {death_delay_max 120}   ; bleeding out, in seconds
{health 1.0}                                  ; health multiplier
;{burst 1.5}                                  ; a commented-out burst multiplier
```

**Note:** `multiplayer.dl` is shared by every network mode, so a change here affects
regular multiplayer too, not only co-op.

---

## C. Engine blockers - confirmed, with evidence

| blocker | symptom | workaround |
|---|---|---|
| **`(include)` from inside a pak looks in the same pak** | a loose file with the same path is ignored, even with an absolute path | your own pak that sorts after the original (`zz_multi.pak`); `set/*` and `properties/*` are not affected |
| **the engine does not check the result of `{spawn}`** | no `.def` -> `can't spawn entity` -> null -> crash | a stub `.def` (30 bytes) before you use the name |
| **a name in the binary != allowed syntax** | `TravelAltitude` is in the exe and crashes the game in a `.ext` | proof is only an occurrence in a real file **of the same type** (`tools/context.pl`) |
| **a macro without its full parameters** | a literal `%crew8` reaches the engine -> access violation | after editing a purchase entry `grep -c '%crew'` must give 0 |
| **a glued line `}{"name"`** | braces balance, the parser silently swallows the block, no trace | terminate the file with a newline before appending; `tools/check-file.pl` |
| **whole-file overrides, not fragments** | 229 changed lines carry 19 full files of someone else's content | a three-way merge on every update - [../maintaining-a-patch.md](../maintaining-a-patch.md) |
| **the log is wiped when the game starts** | a failed attempt + another start = the evidence is gone | copy `game.log` before the next start (`tools/report.pl`) |
| **mods mount once, ~6 s after start** | mod file changes do not get in after going back to the menu | restart the whole game |
| **`Remap actor_id` only while a map loads** | a successful spawn/emit during a battle logs nothing | silence != success; every change needs a visible effect or a probe |
| **parse errors do not go to `game.log`** | `unexpected token` sits in `log/minidumps/*.crash.mdmp.log` | look there, not in game.log |
| **binary offsets do not carry over between builds** | an address from one build lands in another function in the next | the harness computes bounds from `.pdata` on every run |
| **the editor returns to its own copy of the mission** | after Stop changes on disk do not get in | Stop -> F3 -> **Reload** -> START |
| **co-op needs identical files, and copying does not delete** | old files from a previous patch version desync; hashes of the new files will not show it | an explicit delete list; ideally `{delete}` in `mod.info` |
| **`{spawn}` does not create people from a breed** | silence, no effect | people are created only through the purchase path |
| **two player numberings, `{player "255"}` rejected** | `value "255" is invalid for enum` | the human in the editor is `user 255`, in a selector `{player "N"}` |
| **sideways scatter of paratroopers out of reach** | `throw_off dir` has no effect, `random_position` is ignored when spawning on a bone | `offset`, or two planes |
| **`preprocess_sdl` does not exist in this exe** | the tool from the MoW II docs does not work | checked; reading files and the log is what remains |
| **the Lua bot runs only on the host** | `math.randomseed(os.time() * hostId)` | not a blocker, but a scope: Lua changes act on the host side |

---

## D. What is not known - open questions

1. ~~Does a loose file add a new entry to a folder, or only replace an existing one?~~
   **Settled by the corpus** - the VFS merges **per path**, a loose file does not hide the
   folder, and new paths work (360 new breeds in the "Panzergrenadier" mod, entity stubs).
   "Adding to a folder" is not a mechanism: the engine takes a resource by name from a
   file that lists it, so every addition is **two files - the resource and the list**.
   One question remains: does a loose file with a pak's path replace it **entirely**, or is
   the content merged? See [loose-files.md](loose-files.md).
2. **Does the game compare files between players, or only the mod list?** Desyncs were
   observed empirically; the mechanism is unknown. The answer changes the cost of every
   Lua change (host-side) - see [lua-layer.md](lua-layer.md).
3. **`ArmyCP = 4294967295`** in the log and always `FullCommitment` - a bug, or the
   campaign simply never sets that counter.
4. **`{##` as a block switch in your own files** - a mod disabled its detector that way,
   so it works; not checked whether it is allowed in `.set`/`.ext`.
5. **`set/multiplayer/games/cooperative.set`** - a separate co-op mode, never examined.
6. **The map editor manual** (`map_editor(eng).pdf`) not worked through: the `Clip` and
   `Edifice` modes, starting the editor from the command line.

---

## E. Where there is the most to gain

Not a plan, only a judgement of effect against risk:

1. **B2 `points_table_*` and `preparationTime`** - a clean change of battle pace, one
   file, zero logic, easy to measure.
2. **B1 `DefenseLevel` and `Bots CP/MP`** - if you already override this file the
   maintenance cost is zero, and it is exactly the term that scales difficulty with
   campaign progress.
3. **B3 Lua `runtime_config`** - the richest knobs (waves, garrison per flag); mods do not
   ship it, so their updates will not revert it; the cost is a new file in the package.
4. **B4 `multiplayer.dl`** - the strongest effect on how combat feels, but it touches
   regular multiplayer too.
