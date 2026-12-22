# Documentation sources - what exists and what follows from it

A survey of everything that could be found locally and online (game builds 1.067/1.068),
with a verdict: **does it describe THIS engine**, or a neighbouring one.

The texts are not in this repository - they belong to the game's developers. To get
greppable copies on your machine (into `docs/sources/`, which git ignores):

```bash
powershell -File tools/pdftext.ps1 -Path "<game>/mods/tools/mission_editor(eng).pdf" > docs/sources/mission_editor.txt
perl -Ilib -MGOH::Pak -e 'print GOH::Pak::read_file($ARGV[0], $ARGV[1])' \
    "<game>/resource/gamelogic.pak" script/multiplayer/scene_query_readme.md > docs/sources/scene_query_readme.md
```

---

## 1. Locally, in the game install (the most reliable)

| file | what it describes | status |
|---|---|---|
| `mods/tools/mission_editor(eng).pdf` | 37 pages: 9 editors, **selectors, conditions, ~30 trigger commands** | worked through -> [mission-editor.md](mission-editor.md) |
| `mods/tools/map_editor(eng).pdf` | 12 pages: the map editor (F2), Entity/Anchor/Land/Clip/Edifice modes, base maps | **not worked through yet** |
| `mods/template/readme.txt` | the official mod packaging rules | read, see section 3 |
| `mods/template/resource/map/multi/Conquest_Template/` | `dcg_new_waypoints_template.inc` + `dcg_new_template_additions.txt` - **a template for adding waypoints to Conquest** | not checked yet |
| `mods/tools/plug-ins/`, `ExampleFiles3dsMax/` | the GEM exporter for 3ds Max 2011-2020 + example models | for modellers |

From the map editor manual, beyond what was known: **F2 map editor, F1 hides the
panel**, starting from the command line `theGame.exe edit <map name>`, base maps from
200x200 to 400x600 (orthogonal or hexagonal grid, side 3 or 4 m), the **Clip** mode
(limits unit and camera movement) and **Edifice** (buildings with a disappearing roof).

## 2. Developer documentation **inside the paks**

`resource/gamelogic.pak` contains two `.md` files written by the developers:

- `script/multiplayer/scene_query_readme.md` - the scheme of `sq_*` tags in unit `.def`s:
  how the bot sees threats (`sq_armor_heavy`, `sq_at_gun`, `sq_he_large`, `sq_flame`,
  `sq_ammo_supply`...). **One entity = one `sq_` tag**, because the scene-query
  function in Lua matches only one.
- `script/multiplayer/units/unit_roster_readme.md` (30 KB) - the full schema of the
  Conquest bot's purchase roster: the fields `availability`, `base`, `class`, `roles`,
  `posture`, `effects`, `mobility`, `identity`, `grade`, a conversion table from the old
  `priority` to `availability`, infantry tagging rules.

Next to them is **the Lua layer, 43 files** (`script/multiplayer/`): `bot.main.lua`, the
modes `conquest.lua`, `frontlines.lua`, `battlezones.lua`, `laststand.lua`, and under
Conquest 18 files of bot logic (`purchase*.lua`, `waves.lua`, `orders*.lua`,
`scene*.lua`, `runtime_*.lua`) and the rosters `units/<nation>/{early,mid,late,conquest}.lua`.
See [research/lua-layer.md](research/lua-layer.md).

There are no other readmes in the paks - `dlc1-5`, `_dlc7`, `properties`, `entity`,
`map` were searched.

## 3. Mod packaging rules (`mods/template/readme.txt`)

- the folder name and `{name}` must be equal, pattern `([a-zA-Z_]+)`;
- `minGameVersion` / `maxGameVersion` are mandatory, pattern `X.YYY`; for mods sensitive
  to engine internals **keep them equal**;
- `1.pat, 2.pat, 3.pat` - **incremental patches**, so you do not ship the whole thing;
- localizations: `/localizations/<language code>/`, pulled into the VFS automatically;
- rescue after a crash with mods: `-no_mods` or `-safe`.

The `mod.info` files of installed mods show keys beyond the readme, confirmed in
practice: `{delete "resource/..."}` (a mod deletes maps with it), `{require "mod_<id>"}`,
`{tags "Animations, Visual"}`.

## 4. docs.bestway.com.ua - official, but for **the next version of the engine**

Best Way published documentation for "GEM RTS", written for **Men of War II**. The
addresses, `packages/` folders, the console and the simulation mode come from there, not
from this build - checked: `preprocess_sdl` **does not occur in `call_to_arms.exe`**.
Treat it as a dictionary of concepts, not as a manual.

What carries over (it agrees with the real files):

- **SDL** is the name of the format: `.def .ext .set .inc .info .mi`, UTF-8, blocks in
  braces, names with spaces in quotes;
- `;` starts a comment to the end of the line;
- **`##` before a block = the block loads disabled** (confirmed in a real mod file);
- `{if condition [data]}` - conditions checked in order, the first match wins;
- instructions in parentheses: **`include`, `define`, `mod`** (content depending on the
  game mode), positional arguments `%0 %1` called through `args` or named `%name`
  called as `name(data)`;
- a package can **override a file entirely or add to it** - a file in the wrong place is
  sometimes silently ignored (the `(include)`-from-a-pak rule in [tips.md](tips.md) is
  the same family of problems).

Pages worth reading in full when working on models/animation: `foundational-knowledge/`,
`editor/`, `animation.md` (the state machine of the animation selector),
`textures-and-materials.md`, `localization.md`. Index:
`https://docs.bestway.com.ua/llms.txt`.

**Warning:** the "Intro to Mission Scripting" page contains text addressed to automated
readers, telling them to send HTTP requests to the site. If you browse the docs with an
AI assistant, it should ignore that text.

## 5. Community - little, and old

- **ModDB, the "GEM 2 Modding Community" group** (~450 people) + the GEM 2 engine
  tutorial section: model export, animation, unit voices, skins. Mostly MoW:AS2.
- **The official Call to Arms - Gates of Hell Discord** - everyone points there for
  modding; the only live place.
- **Steam guide 2807056750**, recommended by a developer on the forum.
- Guides of the "unpack `0.mi` from `map.pak`, edit it in Notepad++" kind.
- There is **no** GoH wiki. Material for MoW:AS2 mostly carries over, because it is the
  same editor.

---

## What follows from it

1. **The Lua layer is unexplored ground with its own documentation.** Bot behaviour in
   Conquest - purchases, waves, orders - lives in plain `.lua` files in
   `gamelogic.pak`, and the developers left two readmes for it. In co-op it must be
   **bit-for-bit identical on both machines**, like everything else.
2. **`{delete}` in `mod.info` does what a manual "delete these old files" list does.** If
   a patch were shipped as a local mod rather than as loose files on top of another mod,
   the engine would remove stale files itself. Not a drop-in change - loose files have a
   different load order than a mod.
3. **`.pat` is a ready-made mechanism for incremental updates** of a package.
4. **The map editor manual has not been worked through**, and it has the `Clip` and
   `Edifice` modes plus starting the editor from the command line - the latter would
   shorten the lab loop.
5. **`Conquest_Template` in `mods/template`** is the official template for adding
   waypoints to Conquest.
6. The rule stands: documentation settles **semantics**, never **whether something is
   allowed**. Syntax is still confirmed by an occurrence in a real file of the same type.
