# GEM2 modding tips - facts at hand

A cheat sheet: one line = one fact, with a concrete file name or token. The story and
the evidence live in [lessons.md](lessons.md), [testing.md](testing.md),
[research/what-can-be-changed.md](research/what-can-be-changed.md),
[research/lua-layer.md](research/lua-layer.md) and
[documentation-sources.md](documentation-sources.md).

---

## File format (SDL)

- The format is called **SDL**. The same rules for `.def .ext .set .inc .info .mi`. UTF-8, blocks in braces, names with spaces in quotes.
- `;` starts a comment to the end of the line.
- **`##` before a block name loads the block DISABLED.** Confirmed in a real file: a large Workshop mod disables its own tamper detector that way - `{## "hf debugging/error 03"` in its `multi/HF-dcg_script.inc`.
- A condition in a file: `{if condition [data]}`, checked in order, the first match wins.
- Instructions in parentheses: `(include "...")`, `(define "...")`, `(mod ...)`.
- Macro arguments: positional `%0 %1` called through `args`, named `%name` called as `name(data)`.
- **A macro without its full set of parameters lets a literal `%crew8` through to the engine -> access violation.** After editing a purchase entry: `grep -c '%crew'` must give 0.
- **A file may have no newline at the end.** Appending to it then gives `}{"name"` on one line: the braces balance and the parser silently swallows the block. Terminate the file before appending, then `grep -nE '\}[ \t]*\{"'`.
- Before anything goes into the game: `perl tools/check-file.pl <file>` (braces, depth, glued lines, non-ASCII). Files are written with **CRLF**.

## Paks and file layers

- **A pak is a plain ZIP** (the big ones are ZIP64). `GOH::Pak` reads them without unzip; `unzip -l` lists them.
- **Trap:** `unzip` in Git Bash does not take a pattern (`"script/*"` -> "filename not matched"). Loop over the list from `unzip -l` instead - or use `GOH::Pak`.
- **The VFS merges layers per path.** A loose file wins for its own path and does not hide its neighbours in the folder.
- **A new path works** - a loose file that is in no pak is visible (entity stub `.def`s, 360 new breeds in the Panzergrenadier mod).
- **But "adding to a folder" does not exist as a mechanism.** Folders are not scanned; a resource enters the game because **some file names it**. Every addition = two files: the resource + a replaced list.
- **`(include)` from inside a pak looks in the same pak** - even with an absolute path. Workaround: your own pak that sorts after the original (`zz_multi.pak`). This applies to `map/`; in `set/` and `properties/` loose files win as usual.
- Overriding works **by whole file**, not by fragment (not fully proven, but everything points that way - no mod in the corpus does otherwise).
- A mod's own pak mounts together with the mod; the order is in the log (`Mount package ...`).

## A mod as a package

- `mod.info`: `{name}` **must equal the folder name**, pattern `([a-zA-Z_]+)`; `minGameVersion`/`maxGameVersion` are mandatory, pattern `X.YYY`.
- Mods sensitive to engine internals: keep min = max.
- Keys beyond the readme, confirmed in other mods: **`{delete "resource/..."}`** (deletes files on the engine side), **`{require "mod_<id>"}`**, `{tags "..."}`.
- **`1.pat, 2.pat, 3.pat`** - incremental patches, so you do not ship the whole thing.
- Localizations: `/localizations/<code>/`, pulled into the VFS automatically.
- Rescue after a crash with mods: `-no_mods` or `-safe`.
- **The list of active mods lives in a file:** `Documents\My Games\gates of hell\profiles\<id>\options.set`, block `{mods}` with entries `"mod_<id>:0"` (a local mod: the folder name). **The game writes this file on exit**, so change it only with the game closed - `perl tools/lab.pl mods <list>` does that.
- **Mods mount once, ~6 s after the process starts.** Changing mod files needs a game restart; going back to the menu is not enough.

## Editor

- **F2** map editor, **F3** mission editor, **F1** hides the panel.
- **START is the green button in the top left corner** (the PDF manual says "bottom right").
- Loop: edit the `.mi` on disk -> **Stop -> F3 -> Reload -> START**. Without Reload the editor returns to its own copy (`profiles/<id>/editor_last_mission.scn`) and probes fire from the old version.
- The *view* editor has **game speed from 10x to 0.1x** - half a minute of a drop watched in three seconds.
- A map from the command line: `theGame.exe edit <map name>` (`cmdline/edit` exists in the binary, not tried).
- Map editor modes: Entity, Anchor, Land, **Clip** (limits unit and camera movement), **Edifice** (buildings with a disappearing roof).
- **Labels in the mission editor:** a zone `{zone "circle" {position x y 0}{Name "text"}{Radius r}}` in `{Helpers}` - the editor draws it with its name (checked on a mission with 301 labels). Prop entities in a mission look like in a `map` file: `{Entity "x" 0x80NN {Position x y}{xform zl ROT scale S}}`; trenches from the map editor carry `{AreaDisable "cut"}` (a cut baked into the terrain), in a mission they do not.
- Screenshots: **PrintScreen in the game** -> `My Games/gates of hell/screenshots/`. Not from PowerShell - Defender blocks it.

## Log

- `Documents\My Games\gates of hell\log\game.log`, **wiped at every game start** - copy it before the next run.
- `Build: 2026.09.23 ...` around line 97 - the build version.
- `Mod: activate mod <name>` / `disable` - whose configuration really ran. Check it before you interpret a test result.
- `can't spawn entity X` -> no `.def`, a crash is coming. **The engine does not check the result of a spawn.**
- `Remap actor_id X to N` -> the entity was created correctly, but **only while a map loads**; nothing is logged during a battle.
- `no breed found` + `Undefined skin "skeleton"` -> noise, ~280 of them at every mission start.
- **Parse errors (`unexpected token`, a line number) are NOT in `game.log`** - look in `log/minidumps/*.crash.mdmp.log`.
- **`[LUA] Print:`** - the Conquest bot logs its decisions, because `printDebug = true` is **on in the stock game** (`modes/utility.lua:3`): `purchasePressure`, `purchasePlan`, `purchasePick` (lane, unit, grade, weight).
- Silence in the log means neither success nor failure.

## Mission syntax (`.mi`)

- Entities are placed with `{Entity "name" 0x80NN}`, `{Human "breed" 0x80NN}`, `{Inventory ...}` blocks; the position is usually two-component `{Position x y}`, **copy coordinates from a real mission on the same map** (on campaign maps they are in the thousands).
- `{Tags "_my_tag" 0x80NN}` - your own handle for selectors, independent of what you are testing.
- **An empty `{condition}` = the trigger fires once, right after START.** A delay is `{"delay"}{time N}` among the actions - a `{"1.time"}` condition **does not exist**.
- Branching: `{"switch"}` with `{"case"}` (condition + actions) and `{"default"}`.
- **A probe into the log:** send tagged actors to a non-existent waypoint - `{"waypoint"}{who{type actor}{actors{tag _lab}}}{action{type start}{waypoint "900101"}}` -> `Waypoint 900101 not found` in the log. Different numbers = different branches.
- A timer `{"timer"}{time N}{title "key"}` is a poor number display: **it counts down**, so the value disappears. Use waypoints to read numbers.
- `{"spawn"}` in a mission takes `{entity "name"}` and `{waypoint "N"}`. That is **something else** than `{spawn "name"}` in `set/interaction_entity/*.inc`, which is an entity action.
- `{spawn}` **does not create people from a breed** - people are created only through the purchase path.
- Before you use a name in `{spawn}`, make sure a `.def` exists. A stub is enough: `{game_entity {Skeleton}}`, 30 bytes.
- A selector has a **`{player "N"}`** field (filter by owner) - documented, and used in `multi.pak -> fr-kharkov/frontlines.mi`. The human in the editor is `user 255`, but `{player "255"}` is rejected.
- The full list of trigger commands: `mods/tools/mission_editor(eng).pdf`, pages 25-35 -> [mission-editor.md](mission-editor.md).

## Bot and rosters (Lua)

- The bot lives in `resource/gamelogic.pak -> script/multiplayer/`, 45 files. `bot.main.lua` maps the game mode to a file; campaign maps (`campaign_capture_the_flag`) -> `modes/conquest.lua`.
- **The numbers are separate from the logic:** `modes/conquest/runtime_config.lua` is 19 tables without a single decision - waves, garrison per flag, counter-attack, difficulty deltas, force-evaluation weights.
- **The bot runs on the host** - `utility.lua:329` seeds the RNG with the clock (`os.time() * hostId`), so it could not run in parallel in lockstep.
- The developers left two readmes in the pak: `script/multiplayer/scene_query_readme.md` (`sq_*` tags, **one per entity**) and `units/unit_roster_readme.md` (30 KB, the purchase roster schema: `availability`, `grade`, `roles`, `posture`, `effects`, `mobility`).
- A big mod may override **only the rosters and `frontlines.lua`** - leaving the Conquest brain alone, so changes in `modes/conquest/` do not clash with its updates; changes in the rosters do.

## Balance - where things are

- `set/dynamic_campaign/resources_*.set` - `GlobalMaxCP`, `StageCP`, `Bots StartMP/FinishMP/CP`, `DefenseLevel` (the defence budget **multiplied by the number of flags**, grows with progress), `PaybackFactor`, `RiskFactor`.
- `set/dynamic_campaign/values.set` and `set/dynamic_campaign.set` - **describe every key in a comment**. Read them before you start guessing.
- `set/multiplayer/games/campaign_capture_the_flag.set` - `preparationTime`, `flag_capture_time`, `impregnableTimeout`, `points_table_player` vs `points_table_ai` (the file has a table converting the rate into minutes).
- **In Conquest the `{bots}` section of that file is 1.00 everywhere** - the comment says "overridden in dynamic campaign difficulty files". Difficulty from the menu works through `dynamic_campaign`, not here.
- `set/difficulty/multiplayer.dl` - `health`, `death_delay_min/max`. Shared by all of multiplayer.
- Details: [research/what-can-be-changed.md](research/what-can-be-changed.md) section B.

## Engineer fortifications

- `interface.pak` -> `action/fortify.set` - **one place** for every entry of the engineer panel: entity, `{Cost}`, time, animation, `{TerrainRestrictions}`, `{Spacing}`, `{AbleDrag}`, `{AbleRotate}`. Loose: `resource/interface/action/fortify.set` (nobody `(include)`s it, so a replacement gets in). The file itself says it needs a game restart.
- `{AbleDrag}` = dragging a line, `{Spacing}` = the gap between elements. In vanilla only `barricade`, `barricade_sq`, `hedgehog`, `barbwire` drag; trenches (`foxhole`, `foxhole_big`, `mortar_pit`, `tank_cover`) go through `entrenchment_rotate`, which passes an empty `d()`.
- **The vanilla `entrenchment` macro is broken** - it has `d({AbleDrag})` but does not pass `e()`, so `%e` would reach the engine literally. Dragging trenches needs your own copy of `entrenchment_rotate` with `d({AbleDrag}) ... e()`.
- `{AbleDrag}`/`{AbleRotate}`/`{HideLdragArrow}` are parsed by `eInterfaceActionCustom.cpp` (common to every `{Action}`); `{Spacing}`/`{Cost}`/`{Rotation}`/`{AbleEnqueue}`/`{TerrainRestrictions}` - by the soldier's `fortifications` ability table. The perk granting the entries: `set/breed/presets/perks/skills.inc`, the panel: `set/panel_control/right_emplacement.set`.
- Spacing scale: ~40 `.mdl` units per 1 spacing for elements to touch (sandbag 84 u. -> 2.1, wire 63 u. -> 1.4 i.e. a slight overlap, hedgehog 46 u. -> 3.15 i.e. gaps). `extent` in `{obb2}` is **half** the length - multiply by 2. Read the size from `{area "cut"}`/`{obb2}` in the `.mdl` (`tools/preview.pl --info`).
- `{extender "fortification"}` (e.g. `entity/service/-multiplayer/fortification/*.def`, `flag_point_fortification.inc`) is a second mechanism: one entity lays out N elements by `steps`/`radius`/`angle`/`azimuth`/`skip`, in `{level}` stages. Flag defences are built that way - circular geometry, not a line.
- On the Workshop nobody enabled trench dragging on the game's entries; "Fixed Emplacement" / "Panzergrenadier" add a `digging_trench` macro and drag a **short modular segment** `euro_log_trench_dirt_straight_short` with `spacing(2)`. The modular segments (`landscape/cut_entity/trenches/log/*`) are in vanilla.
- **A big mod can ship its own `action/fortify.set`** in its `interface.pak` (another trench tool, other entities). A loose file built on the game's version reverts all of that - the base is always the file from the mod's pak. The same goes for `set/panel_control/right_emplacement.set` and `set/breed/presets/perks/skills.inc`.
- `item(X)` in a fortification entry = an item the unit must carry: it matches the item's tag (`foxhole` = shovels, `trench` = pickaxe, `engineering_fin`) or its name (`shovel_engineer_light`). Every breed with the engineer perk carries `shovel_<nation>` - that is how variants per nation are separated with shared perks.
- The 4x3 panel (`right_emplacement.set`) shares slots: several entries on the same `{position}`, the one the unit has (perk + item) is shown. A `disabled` condition forces a greyed-out button - on a shared slot it has to be removed. The button icon = `interface/scene.pak` -> `scene/panel_control/<action name>_00..03.tga` (64x64, normal/hover/pressed/disabled); the caption = `.pot` `actionbar/<name>` and `options/keys/actions/<name>`.
- A compound fortification = an entity that `on spawn` places others on its bones: `{spawn "X" "bone" x}` (`x` = bone orientation). Pattern: `placement_*` in `interaction_entity/construction/placement.inc`; a skeleton without a model can be written straight into the `.def` (`{Skeleton {bone ...}}`, `placement_*.def` in `entity.pak`). The trench pieces `euro_{log,plank}_trench_dirt_*` and `pillbox` belong to DLCs (Liberation/Airborne/Finest Hour), `45mm_pillbox` to Talvisota - `set/registry/dlc.reg`.

## Model preview without the game (`tools/preview.pl`)

- `perl tools/preview.pl trench_modular -o x.png` - a PNG: top view, elevation, two isometric views, a grid in model units, bones with names, obstacles `{obstacle}` (red), areas `{area}` (blue dashes), volumes `{volume ... {box}}` (orange). Below it, text: the BNDS of every `.ply`, bone positions in entity space, obstacle centres/half-sizes. `--info` = the text only.
- Entity: a short name (looks for `<name>.def`/`.mdl` in every pak), a path in a pak, or a file on disk. Source order: `--source <pak|folder>`, the loose files of the configured mods (`--mod`, default `mod` in `goh-tools.conf`) - where your deployed experiments also live - their paks, then the game's paks. `--find <regex>` lists paths, `--show <path>` prints a `.mdl`/`.def`/`.inc` from a pak.
- A `.def` is read together with its `(include "x.inc")` from the pak - `{extension}` is sometimes only there (`heavy_mg_mg34.def` -> `lafette.inc` -> `mg42_lafette.mdl`). `{placer {place {entity X} {linkbone B} {handlebone H}}}` is drawn too: bone `H` of entity X placed on bone `B` (`--no-placer` turns it off). That is how you see where an MG barrel lands relative to an embrasure (`--elevation +y --section -12`).
- **Assembly:** `--assembly file.txt`, a line = `entity x=.. y=.. z=.. rot=.. scale=..` (or positional `x y z rot scale`); `anchor=body` puts the centre of obstacle `body` at `x,y` instead of the entity origin; `on=1:attach1` positions relative to a bone of instance 1. Example: `examples/assemblies/plot-square.txt` (7x `trench_modular` in a square + `netting_square` 1.6).
- `--elevation +y --section -12` - the elevation from the +y side with everything in front of the plane y=-12 (viewer's side) cut away: a pillbox embrasure wall seen from inside. Sides: `+y -y +x -x`.
- **The game uses a left-handed system** (z up): bones exported from Max have `orientation 1 0 0 / 0 -1 0 / 0 0 1`. Proof: obstacle `body` in `trench_modular` has its centre at y=+5.3, and the planks in `trench001.ply` lie at y=-5.3 - they agree only after flipping. That is why the top view draws **+y down**; then the image is not a mirror.
- Matrices in a `.mdl` (`orientation`, `matrix34`): rows = local axes in the parent's space, `p' = p*R + t`; a bone inherits from its parent. Obstacles and areas are 2D in entity space (after the root transform), volumes - in the space of their `{bone}`.
- **EPLY** (`.ply`): `EPLY`, `BNDS` + 6x f32 (min xyz, max xyz), an optional `SKIN` (u32 n, n x (u8 len + bone name)), `MESH` blocks (u32 flags, u32 first triangle, u32 triangle count, u32 x, **u32 colour only when `x & 0x200`**, u8 len + `.mtl` name, with `SKIN` also u8 n + n bone indices), `VERT` (u32 count, u16 stride 32-60 B, u16 flags; the first 12 B of a vertex = position f32 xyz, then normal, uv...), `INDX` (u32 count, u16 indices; triangles, shared by all `MESH`es). After `INDX` there may be `MROR` (~6k files), `ADJA` (28) or a second glued-on `EPLY` (3) - the geometry has been read by then. Checked on all 172 023 `.ply` files of the game and a big mod: everything reads except `service/land/map.ply` (another format, a `BAS2` block); 23k have `SKIN`, some with zero bones.
- The game's paks are **ZIP64** (`landscape.pak` has `0xFFFFFFFF` as the offset in its EOCD) - `GOH::Pak` handles it, so does `unzip -p`.
- Colours are conventional, from the texture/material name (`log/wood` brown, `net` olive, `land/ground/ridge` earth). Semi-transparent: bones with `{visibility 0}` (terrain shape, e.g. the `land.ply` of a trench), `{blend test}` (camouflage net), `{blend blend}`. Textures are not read; `{polyhedron "x.vol"}` is not drawn.
- Text in the image: a font atlas made once with `ffmpeg drawtext` in `/tmp/goh-preview/` (font: Consolas on Windows; `GOH_FONT` to pick another, `GOH_FONT=none` for no labels). A render takes ~5-15 s (pure Perl, supersampling `--ss 2`; `--ss 1` is faster).

## Documentation - what to use and what not

- `mods/tools/mission_editor(eng).pdf` (37 pages) and `map_editor(eng).pdf` (12) - official, for this game, older than the build. `tools/pdftext.ps1` pulls the text out.
- `mods/template/readme.txt` + `Conquest_Template/` - the official packaging rules and a template for adding waypoints to Conquest.
- **`docs.bestway.com.ua` documents Men of War II, not this engine.** The concepts agree (SDL, `##`, `{if}`, include/define/mod), the details do not - `preprocess_sdl` from that console **does not exist in this exe**. The "Intro to Mission Scripting" page contains text addressed to automated readers, telling them to send HTTP requests - ignore it.
- There is no GoH wiki. Alive: the CtA-GoH Discord, the ModDB group "GEM 2 Modding Community", material for MoW:AS2 (the same editor).

## Rules that save evenings

- **The proof that syntax is allowed is an occurrence in a real file of the same type.** A string in the binary is not proof (`TravelAltitude` is in the exe and crashes the game). `perl tools/context.pl <name>` checks it.
- Documentation settles **semantics**, never whether something is allowed.
- **When three attempts in a row miss - stop guessing and measure.** One run with several variants at once, or a deliberate error that forces the engine to talk.
- One variable per test. A probe must not depend on what it tests.
- Experiments live loose in the mod and **never** go into the package; `preflight.pl` lists them as "files outside the package".
- Multi-line files are written with an editor, not with `perl -i -pe` from a heredoc - that broke a file three times.
- Offsets in the binary do not carry over between builds; compute function bounds from `.pdata` on every run.
