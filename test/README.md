# test/ - deprecated aliases

Before 0.1.0 this folder held the tools themselves, under Polish names. These files are
thin aliases that forward to `tools/`, so scripts and hooks written against the old paths
keep working (Polish commands and options are still accepted). They will be removed in
0.2.0. The real test suite is in [`t/`](../t/).

| old path | new path |
|---|---|
| `test/preflight.pl` | `tools/preflight.pl` |
| `test/sprawdz-plik.pl` | `tools/check-file.pl` |
| `test/sprawdz-klucze.pl` | `tools/check-keys.pl` |
| `test/sprawdz-slownik.pl` | `tools/check-dictionary.pl` |
| `test/kontekst.pl` | `tools/context.pl` |
| `test/lab.pl` | `tools/lab.pl` |
| `test/raport.pl` | `tools/report.pl` |
| `test/mkpak.pl` | `tools/mkpak.pl` |
| `test/snapshot-upstream.pl` | `tools/snapshot-upstream.pl` |
| `test/sondy.inc` | `snippets/probes.inc` |
| `test/straznik.t.pl` | `t/guard.t` |
