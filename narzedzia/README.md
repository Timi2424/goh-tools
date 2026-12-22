# narzedzia/ - deprecated aliases

Before 0.1.0 the tools had Polish names. These files are thin aliases that forward to the
new locations, so scripts and hooks written against the old paths keep working. They will
be removed in 0.2.0.

| old path | new path |
|---|---|
| `narzedzia/Pak.pm` (`Pak::czytaj/lista/jest`) | `lib/GOH/Pak.pm` (`GOH::Pak::read_file/list_files/has_file`) |
| `narzedzia/dds.pl` | `tools/dds.pl` |
| `narzedzia/podglad.pl` | `tools/preview.pl` |
| `narzedzia/skaluj-model.pl` | `tools/scale-model.pl` |
| `narzedzia/zlozenia/plot-kwadrat.txt` | `examples/assemblies/plot-square.txt` (the old file is kept unchanged) |
| `narzedzia/perf/` | `tools/perf/` |
