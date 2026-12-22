#!/usr/bin/perl
# snapshot-upstream.pl - copy into <patch>/upstream/ the versions of the files,
# taken from the paks, that your patch is built on.
#
#   perl tools/snapshot-upstream.pl [--patch <folder>] [--mod <workshop id|folder>]
#
# Why: a patch is mostly modified copies of files from a mod and from the base
# game. When the mod author ships an update, you need to know WHAT YOU CHANGED
# and what THEY changed. With upstream/ that is mechanical:
#
#   diff upstream/X  <patch>/resource/X   = YOUR delta
#   diff upstream/X  <new version in pak>  = THEIR changes
#
# Without it you guess - and that is how "stale overrides" happen, quietly
# reverting the mod author's fixes.
#
# <patch> holds resource/ (your files, same layout as the game's resource/);
# upstream/ is written next to it. Settings: patch_dir, mod; patch_resource and
# patch_upstream when your layout differs (e.g. <patch>/mod/resource).

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use File::Path qw(make_path);
use File::Basename qw(dirname);
use GOH::Config;
use GOH::Pak;
use GOH::Util qw(walk_files usage_exit);

my $USAGE = <<'U';
usage: perl tools/snapshot-upstream.pl [--patch <folder>] [--resource <folder>] [--out <folder>]
                                       [--mod <workshop id|folder>]

For every file in <patch>/resource, finds the same path in the mod's paks
(first) or the game's paks and writes it to <patch>/upstream. Afterwards
`diff -r <patch>/upstream <patch>/resource` is exactly your delta.
--resource / --out override the two folders (patch_resource, patch_upstream).
Defaults: patch_dir and mod from goh-tools.conf.
U
my %opt;
while (@ARGV) {
    my $a = shift @ARGV;
    if    ($a =~ /^(-h|--help)$/) { usage_exit($USAGE, 0) }
    elsif ($a eq '--patch')       { $opt{patch} = shift @ARGV }
    elsif ($a eq '--resource')    { $opt{resource} = shift @ARGV }
    elsif ($a eq '--out')         { $opt{out} = shift @ARGV }
    elsif ($a eq '--mod')         { $opt{mod} = shift @ARGV }
    else                          { print STDERR "unknown argument: $a\n\n"; usage_exit($USAGE, 2) }
}

my $PATCH = GOH::Config::norm_path($opt{patch} // GOH::Config::get('patch_dir'));
my $RES   = GOH::Config::norm_path($opt{resource} // ($opt{patch} ? undef : GOH::Config::get('patch_resource'))
                                   // ($PATCH ? "$PATCH/resource" : undef));
my $OUT   = GOH::Config::norm_path($opt{out} // ($opt{patch} ? undef : GOH::Config::get('patch_upstream'))
                                   // ($PATCH ? "$PATCH/upstream" : undef));
die "no patch folder: use --patch <folder> or set patch_dir in goh-tools.conf\n" unless $RES && $OUT;
die "$RES not found\n" unless -d $RES;
my $GAME = GOH::Config::require_game_dir();
my $MOD  = GOH::Config::mod_dir($opt{mod});

# where to look: [label, pak, prefix to strip from the relative path]
my @src;
for my $base (($MOD ? ([MOD => "$MOD/resource"]) : ()), [GAME => "$GAME/resource"]) {
    my ($who, $res) = @$base;
    push @src, [ $who, "$res/gamelogic.pak",           ''           ],
               [ $who, "$res/properties.pak",          ''           ],
               [ $who, "$res/map/multi.pak",           'map/'       ],
               [ $who, "$res/interface/interface.pak", 'interface/' ];
    push @src, [ $who, "$res/sound/sound.pak", 'sound/' ] if $who eq 'GAME';
}
@src = grep { -f $_->[1] } @src;

my @rel = grep { !/\.pak$/i } walk_files($RES);
printf "patch files: %d\n\n", scalar @rel;

my ($got, $miss) = (0, 0);
for my $rel (@rel) {
    my $found;
    for my $s (@src) {
        my ($who, $pak, $strip) = @$s;
        my $entry = $rel;
        if ($strip) { next unless $entry =~ s/^\Q$strip\E// }
        next unless GOH::Pak::has_file($pak, $entry);
        my $data = GOH::Pak::read_file($pak, $entry);
        my $dst = "$OUT/$rel";
        make_path(dirname($dst));
        open(my $h, '>:raw', $dst) or die "$dst: $!";
        print $h $data;
        close $h;
        printf "  %-5s %-56s %7d B\n", $who, $rel, length $data;
        $found = 1;
        $got++;
        last;
    }
    unless ($found) { printf "  NONE  %-56s (your own file)\n", $rel; $miss++ }
}

printf "\nsnapshotted: %d, without a counterpart in the paks: %d\n", $got, $miss;
print "\nyour delta is now simply:\n  diff -r \"$OUT\" \"$RES\"\n";
