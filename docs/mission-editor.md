# The mission editor - notes on the official manual

The game ships its own documentation of the mission syntax, in the install folder:

```
<game>/mods/tools/mission_editor(eng).pdf     37 pages
<game>/mods/tools/map_editor(eng).pdf
```

It describes selectors, conditions and trigger commands - exactly what otherwise has to
be reconstructed from the binary and from other people's files. **It does not replace
the dictionary from the exe** (it is older than the current build and incomplete), but it
settles semantics you cannot see from a name.

These are notes on it, in our own words, plus what differs in practice. Read the PDF for
the full list. The PDF has no convenient text layer; `tools/pdftext.ps1` pulls the text
out (it inflates the FlateDecode streams).

---

## What it changed in earlier findings

| earlier finding | the manual says |
|---|---|
| `air_state` works **incrementally** | `altitude` is the **flight altitude in metres** - nothing about increments; the observation needs re-measuring |
| `emit` "does not work on a plane" | `emit` **unloads actors at a given waypoint** - without a waypoint there is nowhere to put them |
| player numbering is a mystery | sides are numbered **player 0 ... player 7**, and the editor lets you give them aliases and relations |
| a selector cannot read the owner | the Local selector has a **`player`** field - only entities of that player are selected |

The first two are real corrections, not details: if `altitude` is absolute, a series of
twelve 1200 m increases was a fight with the air-raid system, not with a unit of measure.

---

## The lab: where the fast loop comes from

This is why these notes exist. According to the manual, the top line of the panel is a
button with the mission title; its menu has Save, Reload, Load other mission, Unload the
mission and Leave the mission editor. A Start (Stop) button runs and stops the edited
mission.

So the loop is:

```
edit the .mi on disk  ->  Reload  ->  Start  ->  watch  ->  Stop
```

**Differences in the current build, checked in practice:**

| manual | in reality |
|---|---|
| Start in the bottom right corner | **START** - green, **top left corner** of the screen |
| (not mentioned) | **F2** map editor, **F3** mission editor, **F1** hides the panel |
| (not mentioned) | after Stop the editor goes back to **its own copy** of the mission; without Reload changes on disk do not get in |

The editor can also be started directly on a map: the map editor manual gives
`theGame.exe edit <map name>`, and the binary has `cmdline/edit`. Not tried yet.

**No game restart, no entering a battle, no buying units.** On top of that the *view*
editor has **game speed from 10x down to 0.1x** - a drop that takes half a minute can be
watched in three seconds or in slow motion.

Starting the editor: **Steam -> Gates of Hell -> Play -> "Editor"**
(`binaries/x64/call_to_arms_ed.exe`). The editor has the same mod screen as the game, so
mods are enabled the same way. `tools/lab.pl start --mods ...` sets them for you while
the game is closed.

Practice: [testing.md](testing.md).

---

## Nine editors

Switched with the icon on the left of the panel or with a **number key**.

| no. | editor | used for |
|---|---|---|
| 1 | view | what is visible, **game speed**, **Diplomacy**, **Aliases** |
| 2 | entity | placing units, their properties |
| 3 | group | groups of actors (moving in formation, convoys) |
| 4 | waypoint | routes and commands executed when passing a point |
| 5 | zone | circular and polygonal zones |
| 6 | trigger | commands executed when conditions are met |
| 7 | camera | cameras and key frames |
| 8 | cover | cover |
| 9 | environment | weather, lighting |

**Diplomacy** sets relations between sides: *enemy* (red, they shoot each other),
*ally* (green, shared field of view), *neutral* (yellow, no effect on each other). A
click cycles through them.

---

## Selectors

Three kinds, chosen in the *Edit selector* window:

- **Local** - made on the spot, works only for this one command
- **Waypoint** - only for a command attached to a waypoint; catches every actor at that point
- **Defined** - a named selection created earlier in the trigger editor

### Fields of a local selector

An empty field = no condition set, i.e. **met by everyone**. This matters: an empty
selector catches everything, not nothing.

| field | meaning |
|---|---|
| `mids` | numbers of specific entities, space-separated |
| `tag` | tags |
| `zone` | only from a given zone |
| **`player`** | **only entities of the given player** |
| `relation` | with `player`: adds players in that relation - `neutral`, `enemy`, `ally` |
| `covers` | actors in a given cover |
| `type` | `human`, `auto`, `tank` |
| `state` | `dead`, `not dead`, `operatable`, `not operatable`, `moveable`, `not moveable`, `broken` |
| `components` | with `state`: actors whose component is in that state; can be OR-ed |
| `clip.min` / `clip.max` | limit on the number of selected actors |

The **`player`** field is the missing ownership detector. The manual documents it, and
`multi.pak -> multi/1_frontlines/fr-kharkov/frontlines.mi` really uses it, together with
a tag.

---

## Conditions

`event`, `trigger`, `rand`, `actors`, `entities`, `see_enemy`, `inventory`.

`event` and `trigger` have a **`work` / `on` / `off`** mode - the condition is in
progress, has just started, is not met.

---

## Commands worth knowing

The full list is in the PDF (pages 25-35). These are the ones that caused trouble.

**`player`** - changes which side an actor belongs to. Fields: `selector` and `player`.
The manual's example is taking prisoners. It confirms the command is meant for changing
ownership during the game; there is, however, no "copy the owner of another entity"
variant.

**`actors_state`** - changes the state of an actor. Fields include:
- **`control`** - who controls it: **`user`** (the player) or **`AI`** (the computer)
- `speed` - `slow` / `normal` / `fast`
- `speed_kmh` - speed in km/h, **cannot exceed the actor's maximum speed**

The `control` field is not only in the manual - a large Workshop mod really uses it:

```
{"actor_state"
    {selector ...}
    {control user}
    {fire_mode hold}
    {move_mode hold}
}
```

So the syntax is confirmed in a file of the same type - it meets the rule for what is
allowed. Whether `control user` is enough to make a unit selectable is a question for
the lab.

**`air_state`** - flight control. Fields: `selector`, `ground` (normal flight at the set
altitude, or moving on the ground) and **`altitude` - the flight altitude in metres**.

**`emit`** - **unloads actors at a given waypoint**. Fields: `selector` (where they get
out of) and `waypoint` (.uid or .name) - where to. That explains an earlier failure:
without a waypoint the command has no target, and a vehicle in the air has no way to
"put" anyone anywhere anyway.

**`board`** - getting into a vehicle or a gun. Fields: `mids` (into what) and `place`
(`gunner`, `driver`, `commander`, `charger` or empty). **Used on a waypoint.**

**`wait_crew`** - a vehicle waits until the whole crew and passengers are aboard, and
only then moves. Fields: `selector` (the vehicle) and `units` (mids, space-separated).

---

## What the manual will not tell you

It is older than the current build and describes the editor, not the file format. It
has no `crew_emit`, no `actor_state` with a `{movement}` block, and nothing from the
entity-script layer (`set/interaction_entity/*.inc`). For those the only sources are
still the dictionary from the binary and real game files - `tools/context.pl`.

The rule stands: **an occurrence in a real file of the same type is the only reliable
proof that a name is allowed.**
