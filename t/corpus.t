#!/usr/bin/perl
# corpus.t - GOH::Corpus on a synthetic game: a fake install with two paks, the
# corpus build (extraction + index) and the .ext/.def key check.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use File::Path qw(make_path);

my $tmp = tempdir(CLEANUP => 1);
sub put { my ($f, $t) = @_; (my $d = $f) =~ s{/[^/]+$}{}; make_path($d); open my $w, '>:raw', $f or die "$f: $!"; print $w $t; close $w }

# --- a fake game: resource/gamelogic.pak and resource/entity/entity.pak ---
my $game = "$tmp/game";
put("$tmp/src1/set/a.ext", "{Chassis \"airborne\"\r\n\t{MaxAirborneAltitude 300}\r\n\t{Speed 10}\r\n}\r\n;{TravelAltitude 1}\r\n");
put("$tmp/src1/set/b.mi",  "{triggers {\"t\" {actions {\"fade\" {time 3}}}}}\r\n{altitude 5}\r\n");
put("$tmp/src2/vehicle/c.def", "{game_entity\r\n\t{extension \"c.mdl\"}\r\n\t{speed 1}\r\n}\r\n");
make_path("$game/resource/entity");
for (["$tmp/src1", "$game/resource/gamelogic.pak"], ["$tmp/src2", "$game/resource/entity/entity.pak"]) {
    my $out = `"$^X" "$FindBin::Bin/../tools/mkpak.pl" "$_->[0]" "$_->[1]" 2>&1`;
    die $out if $?;
}

local $ENV{GOH_TOOLS_CONFIG} = "$tmp/none.conf";
local $ENV{GOH_GAME_DIR}     = $game;
local $ENV{GOH_CORPUS_DIR}   = "$tmp/corpus";
delete local $ENV{GOH_MOD};
delete local $ENV{GOH_CORPUS_MODS};
require GOH::Corpus;

{ no warnings 'once'; is($GOH::Corpus::CACHE, "$tmp/corpus", 'corpus_dir from GOH_CORPUS_DIR') }
my @paks = map { $_->[0] } grep { -f $_->[1] } GOH::Corpus::paks();
is_deeply([sort @paks], ['game-entity', 'game-gamelogic'], 'paks found in the fake game');

ok(!GOH::Corpus::has_index(), 'no index before the build');
GOH::Corpus::build(quiet => 1);
ok(GOH::Corpus::has_index(), 'index after the build');
ok(-f "$tmp/corpus/game-gamelogic/set/a.ext", 'text files extracted from the pak');
is_deeply([GOH::Corpus::stale_paks()], [], 'nothing stale right after the build');

# --- tokens ---
my @tk = GOH::Corpus::tokens("{key 1}\n{\"block\" {x param}}\n; {commented 1}\n\"value/path\"\n");
my %kind = map { $_->[0] => $_->[1] } @tk;
is($kind{key}, 'k', 'key {name ...}');
is($kind{block}, 'b', 'block {"name" ...}');
is($kind{param}, 'p', 'parameter inside a block');
ok(!exists $kind{commented}, 'names in comments are not tokens');
ok(!exists $kind{'value/path'}, 'string values are not tokens');

# --- index ---
my ($ix) = GOH::Corpus::load_index('MaxAirborneAltitude', 'Speed', 'TravelAltitude');
ok($ix->{MaxAirborneAltitude}{ext}{k}, 'a .ext key is indexed');
ok(!$ix->{TravelAltitude}, 'a name that only appears in a comment is not indexed');
my (undef, $lc) = GOH::Corpus::load_index('maxairbornealtitude');
ok($lc->{maxairbornealtitude}, 'other-case matches are reported separately');

# --- check_keys: the TravelAltitude class of bug ---
my %lvl = map { $_->{name} => $_->{level} } GOH::Corpus::check_keys(
    "{Chassis \"airborne\"\n\t{MaxAirborneAltitude 500}\n\t{TravelAltitude 100}\n\t{maxairbornealtitude 1}\n\t{altitude 2}\n\t{speed 3}\n}\n", 'ext');
ok(!exists $lvl{MaxAirborneAltitude}, 'a real key passes');
is($lvl{TravelAltitude}, 'missing', 'TravelAltitude: nowhere in the game -> missing');
is($lvl{maxairbornealtitude}, 'case', 'wrong letter case -> case');
is($lvl{altitude}, 'elsewhere', 'only used in a .mi -> elsewhere');
ok(!exists $lvl{speed}, 'a .def key is fine in a .ext (one family)');
is_deeply([GOH::Corpus::check_keys("{x 1}", 'mi')], [], 'only .ext/.def are checked');

# --- the command-line wrappers on the same corpus ---
put("$tmp/mine.ext", "{Chassis \"airborne\"\n\t{TravelAltitude 100}\n}\n");
my $out = `"$^X" "$FindBin::Bin/../tools/check-keys.pl" "$tmp/mine.ext" 2>&1`;
is($? >> 8, 1, 'check-keys.pl exits 1 on a missing key');
like($out, qr/MISSING mine\.ext:2\s+\{TravelAltitude\}/, 'check-keys.pl names the file, line and key');
$out = `"$^X" "$FindBin::Bin/../tools/context.pl" MaxAirborneAltitude 2>&1`;
like($out, qr/\.ext\s+1\s+1\s+0\s+0/, 'context.pl: per-type counts');
like($out, qr/key \{MaxAirborneAltitude \.\.\.\}/, 'context.pl: verdict');

done_testing;
