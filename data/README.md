# data/

Machine-local, generated data. Everything here except this file is ignored by git -
it is either derived from your copy of the game or specific to your machine.

| folder / file | made by | what |
|---|---|---|
| `dictionary/tables.txt`, `enums.txt` | `perl bin/goh dictionary` | script syntax extracted from your game binary ([../docs/dictionary.md](../docs/dictionary.md)) |
| `corpus/` | `perl tools/context.pl --refresh` (or on first use) | the game's text files pulled out of the paks + `index.tsv` |
| `lab/` | `tools/lab.pl` | the lab marker and the last result |
| `report.txt`, `logs/` | `tools/report.pl` | the last report, archived `game.log` and crash logs |
| `perf/` | `tools/perf/record.ps1` | performance recordings and their summaries |

Delete any of it at will; the tools rebuild what they need.
