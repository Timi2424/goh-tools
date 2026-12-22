---
name: campaign-save
description: Safely edit a Gates of Hell dynamic campaign save (.sav = a zip with campaign.scn and status) - stars, research points, purchased orders, soldier equipment, plane state. Use it when a test needs a changed save or the player asks for resources or orders in a campaign.
---

# Editing a campaign save

Saves: `%USERPROFILE%/Documents/My Games/gates of hell/profiles/<id>/campaign/*.sav`.
The file is a ZIP: `campaign.scn` (the army, purchased units with their FULL state) and
`status` (`mp`/`sp`/`ap`/`rp` - resources, `unlockedResearch`). Both CRLF.

## Rules

- **The game must be closed** - it overwrites the save when leaving a battle or the campaign.
- **Backup copies only outside the game folders** (e.g. the session's scratch folder),
  never next to the file: copies inside game folders came back from Steam Cloud and
  broke the game.
- Edit with perl in an unpacked copy, pack with `perl <goh-tools>/tools/mkpak.pl
  <folder> <output.sav>` (an uncompressed zip - the game accepts it), verify with
  `unzip -l` and grep.
- Editing a save changes the test conditions - note it in the project log (what, why,
  where the backup is), otherwise results are not comparable.

## What lives where

- Purchased orders/units: `{CampaignSquads {"<unit>" "<slot>" ids...}}`;
  slot `"stage_specials"` = picked for the mission, `""` = reserve.
- **The save keeps the equipment of every soldier**
  (`{item "..." {cell x y}{user "head"}}`). A breed change affects only NEW purchases -
  units already bought have to be fixed in the save.
- **The plane of a purchased order**: `{Chassis "airborne" {Altitude N}}` =
  `MaxAirborneAltitude` from its .def at the time of saving.
- Every entity in the save must exist in the game - `can't spawn entity X` while loading
  ends in a crash. A removed entity needs a stub .def.

## Recipe

```bash
S=<work folder outside the game>; D="<campaign folder>"; F="<name>.sav"
mkdir -p $S/backup-<reason> && cp "$D/$F" $S/backup-<reason>/
rm -rf $S/sav && mkdir -p $S/sav/in && cd $S/sav/in && unzip -q "$D/$F"
perl -pi -e 's/<old>/<new>/g' campaign.scn     # keeps CRLF
grep -c '<new>' campaign.scn
perl <goh-tools>/tools/mkpak.pl $S/sav/in $S/sav/out.sav
unzip -l $S/sav/out.sav && cp $S/sav/out.sav "$D/$F"
```
