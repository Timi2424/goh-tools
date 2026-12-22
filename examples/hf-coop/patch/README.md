# One-off patch scripts (example)

Small scripts written for single experiments on the *Horten's Frontline* co-op patch
(the paratrooper drop in Conquest). They are kept as examples of the safe way to edit
GEM2 files from a script:

- read and write in `:raw` mode, so the game's CRLF line endings survive;
- match the exact original text and `die` when it is not there, instead of guessing;
- change one block, print what was changed;
- run `perl tools/check-file.pl <file>` afterwards (braces, glued lines).

| script | what it did |
|---|---|
| `fixbuy.pl` | turned the C-47 purchase entry into `squad_vehicle10` with a full paratrooper crew |
| `fixbuy2.pl` | the same as `squad_vehicle7` - seven crews, no unsubstituted `%crewN` (that crashed the game) |
| `fixtime.pl` | replaced `{"1.time" ...}` conditions (a term that does not exist) with a `{"delay"}` action |
| `fixdef.pl` | axis test: which `offset` axis puts a parachute in the air |
| `fixdef2.pl` | does `{impulse up ...}` throw the canopy upwards |
| `fixdef3.pl` | a full drop: five chutes 80 units apart, each followed by a paratrooper |

They take the target file as the only argument and edit it in place - run them on a copy
in your project, never inside the game folder.
