#!/usr/bin/perl
# tools.t - every command-line tool on a synthetic game: --help, exit codes, and one real
# run each (preflight on a fake mod, preview and scale-model on a hand-made model, probes,
# snapshot-upstream, the bin/goh dispatcher and the pre-0.1.0 aliases).

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use File::Path qw(make_path);

my $R   = "$FindBin::Bin/..";
my $tmp = tempdir(CLEANUP => 1);
sub put { my ($f, $t) = @_; (my $d = $f) =~ s{/[^/]+$}{}; make_path($d); open my $w, '>:raw', $f or die "$f: $!"; print $w $t; close $w }
sub run { my $out = `"$^X" @_ 2>&1`; return ($? >> 8, $out) }
sub q_ { join ' ', map { qq{"$_"} } @_ }

# ---------- a synthetic game, mod and model ----------
my $game = "$tmp/game";
my $mod  = "$tmp/mod";

# EPLY mesh: a 10x10 quad at z=0, two triangles, one material
my @v = ([0, 0, 0], [10, 0, 0], [10, 10, 0], [0, 10, 0]);
my $vert = join '', map { pack('f<3', @$_) . pack('f<3', 0, 0, 1) . pack('f<2', 0, 0) } @v;
my $ply = 'EPLY' . 'BNDS' . pack('f<6', 0, 0, 0, 10, 10, 0)
        . 'MESH' . pack('V4', 0, 0, 2, 0) . chr(5) . 'a.mtl'
        . 'VERT' . pack('Vvv', 4, 32, 0) . $vert
        . 'INDX' . pack('V', 6) . pack('v6', 0, 1, 2, 0, 2, 3);
my $mdl = "{Skeleton\r\n\t{bone \"root\"\r\n\t\t{VolumeView \"box.ply\"}\r\n\t\t{Position 1 2 3}\r\n\t}\r\n}\r\n"
        . "{obstacle \"body\" {obb2 {center 5 5} {extent 5 5} {axis 1 0}}}\r\n";
put("$tmp/model/test/box/box.mdl", $mdl);
put("$tmp/model/test/box/box.ply", $ply);
put("$tmp/model/test/box/a.mtl",   "{material {diffuse \"wood.dds\"} {blend \"none\"}}\r\n");
put("$tmp/model/test/box/box.def", "{game_entity {extension \"box.mdl\"}}\r\n");
make_path("$game/resource/entity", "$mod/resource/set");
is((run(q_("$R/tools/mkpak.pl", "$tmp/model", "$game/resource/entity/test.pak")))[0], 0, 'mkpak builds the entity pak');

# the mod's loose files: one good, one with a glued line, one spawning a missing entity
put("$mod/resource/set/good.inc", "{\"ok\"\r\n\t{on spawn {spawn \"box\" \"root\"}}\r\n}\r\n");
put("$mod/resource/set/glued.inc", "{\"a\" {on x}\r\n}{\"b\" {on y}}\r\n");
put("$mod/resource/set/spawn.inc", "{\"c\" {on spawn {spawn \"no_such_entity\"}}}\r\n");

local $ENV{GOH_TOOLS_CONFIG} = "$tmp/none.conf";
local $ENV{GOH_GAME_DIR}     = $game;
local $ENV{GOH_USER_DIR}     = "$tmp/user";
local $ENV{GOH_CORPUS_DIR}   = "$tmp/corpus";
local $ENV{GOH_FONT}         = 'none';
delete local $ENV{$_} for qw(GOH_MOD GOH_PACKAGE_DIR GOH_LAB_DIR GOH_PATCH_DIR GOH_PREVIEW_MODS);

# ---------- --help everywhere ----------
for my $t (qw(check-file check-keys check-dictionary context preflight lab report snapshot-upstream
              mkpak dds preview scale-model)) {
    my ($rc, $out) = run(q_("$R/tools/$t.pl", '--help'));
    is($rc, 0, "tools/$t.pl --help exits 0");
    like($out, qr/usage/i, "tools/$t.pl --help prints usage");
}
for my $t (qw(harness dictionary)) {
    my ($rc) = run(q_("$R/pe/$t.pl", '--help'));
    is($rc, 0, "pe/$t.pl --help exits 0");
}
my ($rc, $out) = run(q_("$R/bin/goh", 'help'));
is($rc, 0, 'bin/goh help');
like($out, qr/preflight.*preview/s, 'bin/goh lists the commands');
($rc, $out) = run(q_("$R/bin/goh", 'config'));
like($out, qr/game_dir\s+\Q$game\E/, 'goh config shows GOH_GAME_DIR');
($rc) = run(q_("$R/bin/goh", 'no-such-command'));
is($rc, 2, 'unknown goh command -> exit 2');

# ---------- check-file ----------
($rc, $out) = run(q_("$R/tools/check-file.pl", "$mod/resource/set/good.inc"));
is($rc, 0, 'check-file: clean file -> 0');
($rc, $out) = run(q_("$R/tools/check-file.pl", "$mod/resource/set/glued.inc"));
is($rc, 1, 'check-file: glued line -> 1');
like($out, qr/ERROR .*glued\.inc:2: glued line/, 'check-file names file and line');

# ---------- preflight on the fake mod ----------
($rc, $out) = run(q_("$R/tools/preflight.pl", '--mod', $mod));
is($rc, 1, 'preflight fails on the glued line');
like($out, qr/ERROR set\/glued\.inc:2\s+glued line/, 'preflight: glued line reported');
like($out, qr/warn\s+set\/spawn\.inc\s+spawn "no_such_entity"/, 'preflight: missing spawn entity reported');
unlike($out, qr/spawn "box"/, 'preflight: an entity that exists in the game paks passes');
like($out, qr/no dictionary|names/, 'preflight: name check section present');

# ---------- check-dictionary ----------
put("$tmp/dict/tables.txt", "=== 0x01  eHelperCommand.cpp entries: 1\n  fade  Helper::eFade  trigger  time\n");
put("$tmp/lab/m.mi", "{triggers {\"t\" {actions {\"fade\" {time 1}} {\"fadee\" {time 1}}}}}\n");
($rc, $out) = run(q_("$R/tools/check-dictionary.pl", "$tmp/dict/tables.txt", "$tmp/lab"));
is($rc, 1, 'check-dictionary: a typo in an action name -> 1');
like($out, qr/fadee\s+1 file/, 'check-dictionary names the unknown action');
like($out, qr/^RESULT: 1 names used outside the dictionary/m, 'check-dictionary RESULT line');

# ---------- preview: info and a PNG ----------
($rc, $out) = run(q_("$R/tools/preview.pl", '--info', 'box', '--no-mod'));
is($rc, 0, 'preview --info finds an entity by short name') or diag $out;
like($out, qr/bone root: \(1 2 3\)/, 'preview: bone position from {Position}');
like($out, qr/box\.ply \(bone root\): BNDS x 0\.\.10 y 0\.\.10 z 0\.\.0, 2 tris, a\.mtl/, 'preview: mesh, BNDS and material');
like($out, qr/obstacle "body": centre \(5 5\) half-size \(5 5\) axis \(1 0\)/, 'preview: obstacle');
($rc, $out) = run(q_("$R/tools/preview.pl", 'box', '--no-mod', '--width', '400', '--ss', '1', '-o', "$tmp/box.png"));
is($rc, 0, 'preview renders a PNG') or diag $out;
my $png = do { open my $h, '<:raw', "$tmp/box.png" or die; local $/; <$h> };
is(substr($png, 0, 8), "\x89PNG\r\n\x1a\n", 'the output is a PNG');
is(join('x', unpack 'NN', substr($png, 16, 8)), '400x' . (unpack 'N', substr($png, 20, 4)), 'PNG width is --width');
put("$tmp/asm.txt", "title test\nbox x=0 y=0\nbox x=20 y=0 rot=90\n# Polish keywords from before 0.1.0\nbox x=40 obr=180 skala=2 nazwa=pl\n");
($rc, $out) = run(q_("$R/tools/preview.pl", '--assembly', "$tmp/asm.txt", '--info', '--no-mod'));
like($out, qr/#2 box\s+pos \(20 0 0\) rot 90/, 'assembly: English keys');
like($out, qr/#3 pl\s+pos \(40 0 0\) rot 180 scale 2/, 'assembly: Polish keys still work');

# ---------- scale-model ----------
($rc, $out) = run(q_("$R/tools/scale-model.pl", "$game/resource/entity/test.pak", 'test/box/box.mdl', '2', "$tmp/scaled", 'x2'));
is($rc, 0, 'scale-model: uniform') or diag $out;
my $m2 = do { open my $h, '<:raw', "$tmp/scaled/x2.mdl" or die; local $/; <$h> };
like($m2, qr/\{Position 2 4 6\}/, 'scale-model: Position doubled');
like($m2, qr/\{center 10 10\}/, 'scale-model: obstacle centre doubled');
like($m2, qr/VolumeView "x2_box\.ply"/, 'scale-model: mesh renamed with the prefix');
my $p2 = do { open my $h, '<:raw', "$tmp/scaled/x2_box.ply" or die; local $/; <$h> };
is_deeply([unpack 'f<6', substr($p2, 8, 24)], [0, 0, 0, 20, 20, 0], 'scale-model: BNDS doubled');
like($m2, qr/\A; scale-model\.pl: test\/box\/box\.mdl x2\r\n/, 'scale-model: header comment names the script');
run(q_("$R/tools/scale-model.pl", '--tag', 'old-name.pl', "$game/resource/entity/test.pak", 'test/box/box.mdl', '2', "$tmp/scaled", 't2'));
my $mt = do { open my $h, '<:raw', "$tmp/scaled/t2.mdl" or die; local $/; <$h> };
like($mt, qr/\A; old-name\.pl: test\/box\/box\.mdl x2\r\n/, 'scale-model --tag sets the header name');
($rc, $out) = run(q_("$R/tools/scale-model.pl", "$game/resource/entity/test.pak", 'test/box/box.mdl', '1,2,1', "$tmp/scaled", 'y2'));
is($rc, 0, 'scale-model: per axis') or diag $out;
my $py = do { open my $h, '<:raw', "$tmp/scaled/y2_box.ply" or die; local $/; <$h> };
is_deeply([unpack 'f<6', substr($py, 8, 24)], [0, 0, 0, 10, 20, 0], 'scale-model per axis: only y doubled');

# ---------- probes ----------
require GOH::Probes;
my @hits = GOH::Probes::scan(["a\n", "Waypoint 999999 not found\n", "x goh_probe_owner y\n", "Waypoint 1 not found\n"]);
my %h = map { $_->{name} => $_->{count} } @hits;
is($h{'waypoint probe'}, 2, 'probes: waypoint probe counted');
is($h{'probe marker'}, 1, 'probes: goh_probe marker');
is(scalar(GOH::Probes::scan(["hf_sonda here\n"])), 1, 'probes: the pre-0.1.0 hf_sonda marker');

# ---------- lab status / report without a game running ----------
($rc, $out) = run(q_("$R/tools/lab.pl", 'status'));
is($rc, 0, 'lab status runs');
like($out, qr/marker\s*:/, 'lab status prints the marker line');
($rc, $out) = run(q_("$R/tools/lab.pl", 'stan'));
is($rc, 0, 'lab: Polish command alias (stan)');
($rc, $out) = run(q_("$R/tools/lab.pl", 'nonsense'));
is($rc, 2, 'lab: unknown command -> 2');

# ---------- snapshot-upstream on a fake patch ----------
put("$tmp/patch/resource/entity/test/box/box.def", "changed\r\n");
put("$tmp/patch/resource/set/mine_only.inc", "x\r\n");
make_path("$mod/resource");
put("$tmp/src-gl/entity/test/box/box.def", "{game_entity {extension \"box.mdl\"}}\r\n");
run(q_("$R/tools/mkpak.pl", "$tmp/src-gl", "$game/resource/gamelogic.pak"));
($rc, $out) = run(q_("$R/tools/snapshot-upstream.pl", '--patch', "$tmp/patch", '--mod', $mod));
is($rc, 0, 'snapshot-upstream runs') or diag $out;
ok(-f "$tmp/patch/upstream/entity/test/box/box.def", 'snapshot-upstream copied the original');
like($out, qr/NONE\s+set\/mine_only\.inc/, 'snapshot-upstream reports files without an original');

# ---------- pre-0.1.0 aliases still work ----------
($rc) = run(q_("$R/test/sprawdz-plik.pl", "$mod/resource/set/glued.inc"));
is($rc, 1, 'test/sprawdz-plik.pl (alias) keeps the exit code');
($rc, $out) = run(q_("$R/test/mkpak.pl", "$tmp/model", "$tmp/alias.pak"));
is($rc, 0, 'test/mkpak.pl (alias)');
($rc, $out) = run(q_("$R/narzedzia/podglad.pl", '--info', 'box', '--bez-hortena'));
like($out, qr/bone root/, 'narzedzia/podglad.pl (alias) with a Polish option');
($rc, $out) = run(q_("$R/narzedzia/dds.pl"));
is($rc, 2, 'narzedzia/dds.pl (alias) runs as a command');

done_testing;
