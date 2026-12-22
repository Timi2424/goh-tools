# The Lua layer - the Conquest bot, rosters, what is safe to change

*Research notes (game builds 1.067/1.068), written while working on a co-op patch for a
large Workshop mod. The findings about the engine are general.*

Source: `resource/gamelogic.pak`, path `script/multiplayer/` (45 files, ~520 KB), plus
the two developer readmes described in [../documentation-sources.md](../documentation-sources.md).

Extracting: **`unzip` in Git Bash does not match the pattern** `"script/*"` ("filename
not matched"). Either loop file by file over the `unzip -l` list, or read the files with
`GOH::Pak`:

```bash
perl -Ilib -MGOH::Pak -e 'print "$_\n" for grep { m{^script/multiplayer/} } GOH::Pak::list_files($ARGV[0])' \
    "<game>/resource/gamelogic.pak"
```

---

## 1. How it fits together

```
bot.main.lua                  <- entry point, maps the game mode to a file
  campaign_capture_the_flag -> modes/conquest.lua     <- the dynamic campaign maps
  frontlines                -> modes/frontlines.lua
  battle_zones, ammunition  -> modes/battlezones.lua
  evacuation                -> modes/laststand.lua
```

`conquest.lua` is only glue: it `require`s 19 modules and four event functions
(`OnGameStart`, `OnGameQuant`, `OnGameSpawn`, `OnPrepTimeOver`) hooked into
`BotApi.Events`. All the content is in `modes/conquest/`:

| file | role |
|---|---|
| `runtime_config.lua` | **19 tables of numbers only** - timings, waves, difficulty, weights. Zero logic. |
| `runtime_state.lua`, `runtime_context.lua` | match state, building the context |
| `purchase_profiles.lua` | rolls the "force" (`infantry_force` / `armored_force`) and splits the budget into **lanes** (`armored_body`, `anti_tank_force`, `artillery_support_force`, ...) |
| `purchase_scoring.lua` | 60 functions: from a unit's tags computes its fit for a lane, its weight, and **picks by weighted random draw** |
| `purchase.lua` | the `IsUnitAvailable` filter, choosing the garrison spawn point per class (infantry/MG/gun/vehicle) |
| `purchase_pressure.lua` | modifiers of the number of purchases: difficulty, risk, battle scale (CP), player commitment |
| `waves.lua` | how many waves, how many units per wave, cooldowns |
| `attacker_pressure.lua`, `attacker_wave_off.lua`, `attacker_failure.lua` | when to send the next wave, when to call an attack lost |
| `defender_counterattack.lua` | counter-attack after losing a flag |
| `scene.lua`, `scene_memory.lua`, `combat_pressure.lua` | a snapshot of both sides' forces through scene-query |
| `orders.lua`, `orders_flags.lua` | choosing a flag and orders for squads |
| `battle_result.lua` | deciding the battle |

API surface: `BotApi.Instance` (playerId, army, difficulty, team, hostId), `BotApi.Scene`
(Flags, Squads, Waypoints, `GetVar`/`SetVar`, `QueryScene`, `IsSquadTagged`),
`BotApi.Commands` (`Spawn`, `SpawnAt`, `CaptureFlag`, `SeekAndDestroy`, `IsUnitAvailable`,
`Income`, `GameOver`), `BotApi.Conquest` (`ArmyCP`, `ArmyCPLimit`, `Risk`,
`FirstPlayerId`, `DefenderBotId`), `BotApi.Events` (Subscribe, SetQuantTimer).

**`BotApi.Scene:SetVar` is a bridge to the mission script** - the same variables a `.mi`
reads. So the bot and `dcg_script.inc` talk through variables.

## 2. Rosters

`units/<nation>/{early,mid,late,conquest}.<nation>.lua`. One file = one list:

```lua
Purchases["conquest.ger"] = { {Repeat = 0, Units = {
  {availability = "1.4", base = {"Infantry","Squad"}, class = {}, grade = "Grade2",
   posture = {"Offensive"}, roles = {"Assault"}, effects = {"VsInfantry"},
   unit = "squad_sturmgren_con(ger)"},
```

Which file loads is chosen by `utility.lua`: `units/<army>/<mode>.<army>`. The meaning
of every field is described in the developers' `unit_roster_readme.md`. Separately, the
unit's `.def` carries **one** `sq_*` tag - what it is for the threat sensor
(`scene_query_readme.md`).

**The big mod overrides only the rosters and `frontlines.lua`** - 31 files, none of the
Conquest brain. Its `conquest.ger.lua` has 357 entries against 185 in the stock game (the
new `availability`/`grade` schema), but its `*f.<nation>.lua` (frontlines) files run on
**the old `priority` + `type={"Class2",...}` schema**. The first entry of its roster is
`detect_error_vehicle` - its own canary for a broken list.

## 3. What this means for co-op

**The bot runs on one side.** `utility.lua:329`:

```lua
math.randomseed(os.time() * BotApi.Instance.hostId)
```

A seed from the wall clock. If this code ran in parallel on both machines in a lockstep
simulation, the match would desync in the first second - and it does not. So the bot
acts as a virtual player on the host and sends orders, rather than being computed on
each machine. **That does not lift the rule that files must be identical** - it was never
checked separately and there is no reason to risk a match on it; treat Lua like any other
file of a package.

**Overriding with a loose file works** - an abandoned replacement of `conquest.lua` +
`runtime_context.lua` was loaded. `game.log` even shows the resolved paths:

```
[LUA] DBG: trying to load file resource/script/multiplayer/modes/conquest.lua
[LUA] DBG: Loading resource/script/multiplayer/modes/conquest.lua
```

**A mod's tamper detector can be disabled with `##`.** In the mod studied, the
`hf_check_compat$` check is still in its `multi/HF-dcg_script.inc`, but the whole block
is `{## "hf debugging/error 03"` - a **disabled block** (`##` from the SDL documentation,
confirmed here in a real mod file).

### Risk by file type

| file | risk of replacing it | why |
|---|---|---|
| `modes/conquest/runtime_config.lua` | **low** | numbers only; mods do not ship it, so their updates will not revert it |
| `modes/conquest/purchase_profiles.lua` | low-medium | data + a bit of draw logic |
| `units/<nation>/*.lua` | **high** | mods ship and update them - every change of yours needs a three-way merge on their update ([../maintaining-a-patch.md](../maintaining-a-patch.md)) |
| `modes/conquest/*.lua` with logic | medium | a mod update will not revert them, but a Lua error silently breaks the bot |
| `utility.lua`, `bot.main.lua` | high | shared by every mode |

### A measuring channel that is already there

`utility.lua:3` has **`printDebug = true` in the stock game**, and every decision of the
bot lands in `game.log` with the prefix `[LUA] Print:`. From one match:

```
purchasePressure defender_opening base= 8 pressureAdjusted= 12 risk= low riskDelta= -1
  difficulty= hard difficultyDelta= 1 cpStage= Stage5 battleScaleDelta= 3
  ArmyCP= 4294967295 ArmyCPLimit= 440 commitment= FullCommitment commitmentDelta= 1
purchasePlan phase= defender_opening targetBudget= 24 primary= armored_force
  secondary= anti_tank_force lanes= armored_body=7,armored_infantry_support=10,...
purchasePick phase= defender_opening lane= armored_body unit= bt2_da2 grade= Grade1
  platform= Tank cost= 1 weight= 0.4554
```

A free probe: you see the lane, the unit, the weight and every component of the
pressure. Nothing to inject, just read the log after the match.

### One thing to check - it looks like a bug

`ArmyCP= 4294967295` is `0xFFFFFFFF`, i.e. -1 in a counter that was never set.
`GetPlayerBattleCommitmentBand` (`purchase_pressure.lua:86`) only guards against `nil` and
`cpLimit <= 0`, so it computes `4294967295 / 440` and **always** gets `FullCommitment` -
in that match +1 unit for the defender's garrison. If ArmyCP is never set in the dynamic
campaign, the whole "player commitment" term is dead and always pushes the same way. To
confirm: one Conquest battle and `grep purchasePressure game.log`.

## 4. Where the real knobs are

Everything below is a number change in `runtime_config.lua`, without touching logic:

- `AttackerWaves` - `MaxWavesMin/Max` (4-5), `MinUnits/MaxUnits` (5-6), wave shape
  (`escalating`, `flat`, `frontloaded`, `last_push`);
- `AttackerDynamicWaveOff` - the gap between waves (135/165/210 s depending on the
  previous wave) and a correction for progress on flags;
- `DefenderOpening` - a garrison of 7-8 units **per flag**, `MaxDuration` 60 s,
  `UnitsHoldMovement`;
- `DefenderCounterattack` - 3-5 units, `ResponseChance` 0.75, `MaxTotal` 3;
- `PurchasePressure.DifficultyPurchaseCountDelta` - how much each difficulty level adds
  (heroic: +1/+2/+2);
- `CombatPressureWeights` / `AssaultWeights` / `PlayerDefenseWeights` - how the bot
  values your forces (e.g. heavy armour = 30 infantrymen in pressure, 18 in an assault);
- `PurchaseScoring` (lines 390-630) - the weights of `availability`, `grade`, classes and
  lanes.

For co-op the interesting part is that **the pressure scales with the number and
strength of players** (`PlayerBattleScalePurchaseCountDelta` by CP thresholds,
`commitment` by CP use). So "too easy / too hard with two players" is tuned here, not in
the difficulty setting.

---

**The rule stands:** a file you replace goes into the package for every player, and on a
mod update you do a three-way comparison. Change a roster only when you really have to -
it is the mod author's territory.
