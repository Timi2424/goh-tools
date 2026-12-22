#!/usr/bin/perl
# report.pl - one command, the whole state into one file
#
#   perl tools/report.pl
#
# Collects: game version, the preflight check, your delta against upstream,
# game.log triage, the crash log and probe hits, and writes them to
# data/report.txt. Meant for one person to run one command and the other side
# (an assistant, a teammate) to read the file - no copy-pasting, no describing
# from memory.
#
# It also archives game.log into data/logs/, because the game wipes it at
# every start.
#
# Settings (env GOH_<KEY> or goh-tools.conf): mod (preflight + pak dates),
# patch_dir (a folder with upstream/ and resource/ for the delta section).

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Config;
use GOH::Probes;
use GOH::Util qw(walk_files is_running usage_exit);
use POSIX qw(strftime);

my $USAGE = <<'U';
usage: perl tools/report.pl

Writes data/report.txt: game build, preflight output, your delta (patch_dir),
game.log summary (crashes, spawn errors), the newest crash log, probe hits.
Archives game.log and crash logs into data/logs/.
U
usage_exit($USAGE, 0) if @ARGV && $ARGV[0] =~ /^(-h|--help)$/;

my $ROOT  = GOH::Config::root();
my $GAME  = GOH::Config::game_dir() // '';
my $MOD   = GOH::Config::mod_dir();
my $PATCH = GOH::Config::norm_path(GOH::Config::get('patch_dir'));
my $P_RES = GOH::Config::norm_path(GOH::Config::get('patch_resource') // ($PATCH ? "$PATCH/resource" : undef));
my $P_UP  = GOH::Config::norm_path(GOH::Config::get('patch_upstream') // ($PATCH ? "$PATCH/upstream" : undef));
my $USER  = GOH::Config::user_dir() // '';
my $LOG   = "$USER/log/game.log";
my $DUMPS = "$USER/log/minidumps";
my $OUT   = "$ROOT/data/report.txt";
my $GAMELOG = [];   # game.log contents, filled below, read by the PROBES section

mkdir "$ROOT/data" unless -d "$ROOT/data";
open(my $R, '>', $OUT) or die "$OUT: $!";
sub say_ { print $R "$_[0]\n"; print "$_[0]\n" }
sub hdr  { say_(''); say_("=" x 64); say_(" $_[0]"); say_("=" x 64) }

say_("REPORT  " . strftime("%Y-%m-%d %H:%M:%S", localtime));

# ---------- versions ----------
hdr("VERSIONS");
my $acf = "$GAME/../../appmanifest_$GOH::Config::APP_ID.acf";
if (open(my $h, '<', $acf)) {
    local $/;
    my $t = <$h>;
    close $h;
    say_("  game buildid : " . ($t =~ /"buildid"\s+"(\d+)"/ ? $1 : '?'));
    my %b;
    $b{$1} = 1 while $t =~ /"BetaKey"\s+"([^"]+)"/g;
    say_("  branches     : " . join(', ', sort keys %b));
} else { say_("  game         : " . ($GAME || 'not found (goh config)')) }
if ($MOD) {
    for my $p ("$MOD/resource/gamelogic.pak", "$MOD/resource/map/multi.pak") {
        next unless -f $p;
        my @s = stat $p;
        say_(sprintf("  %-22s %s", (split m{/}, $p)[-1], strftime("%Y-%m-%d %H:%M", localtime $s[9])));
    }
}
say_("  game         : " . (is_running('call_to_arms.exe')    ? 'RUNNING' : 'closed'));
say_("  editor       : " . (is_running('call_to_arms_ed.exe') ? 'RUNNING' : 'closed'));

# ---------- file check ----------
hdr("FILE CHECK (preflight)");
if ($MOD) { say_($_) for split /\n/, `"$^X" "$FindBin::RealBin/preflight.pl" 2>&1` }
else      { say_("  no mod configured (mod in goh-tools.conf) - skipped") }

# ---------- delta ----------
hdr("YOUR DELTA");
if ($P_RES && $P_UP && -d $P_UP && -d $P_RES) {
    my $sum = 0;
    for my $rel (walk_files($P_RES)) {
        next unless -f "$P_UP/$rel";
        my $d = () = `diff "$P_UP/$rel" "$P_RES/$rel" 2>/dev/null` =~ /^[<>]/mg;
        $sum += $d;
        say_(sprintf("  %-54s %4d lines", $rel, $d));
    }
    say_('');
    say_("  TOTAL: $sum lines");
} else { say_("  no patch folders (patch_dir, or patch_resource + patch_upstream) - see tools/snapshot-upstream.pl") }

# ---------- log ----------
hdr("GAME.LOG");
if (-f $LOG) {
    my @s = stat $LOG;
    say_(sprintf("  from %s, %d B", strftime("%Y-%m-%d %H:%M", localtime $s[9]), $s[7]));
    open(my $h, '<', $LOG) or die "$LOG: $!";
    my @t = <$h>;
    close $h;
    my %c;
    for (@t) {
        $c{crash}++   if /\*{5} Exception/;
        $c{spawn}++   if /can't spawn entity/;
        $c{breed}++   if /no breed found/;
        $c{unitmgr}++ if /not registerd in unit/;
    }
    say_('');
    say_(sprintf("  crashes           : %d", $c{crash}   // 0));
    say_(sprintf("  can't spawn       : %d", $c{spawn}   // 0));
    say_(sprintf("  no breed found    : %d   (noise)", $c{breed} // 0));
    say_(sprintf("  not registerd     : %d   (noise)", $c{unitmgr} // 0));

    if ($c{crash}) {
        say_('');
        say_("  --- CRASH ---");
        for my $i (0 .. $#t) {
            next unless $t[$i] =~ /\*{5} Exception/;
            say_("  $_") for map { s/\s+$//r } @t[$i .. ($i + 18 > $#t ? $#t : $i + 18)];
            last;
        }
    }
    my @e = grep { /can't spawn entity|Remap actor_id/ } @t;
    if (@e) {
        say_('');
        say_("  --- entities (last 20) ---");
        say_("  " . ($_ =~ s/\s+$//r)) for @e[($#e > 19 ? $#e - 19 : 0) .. $#e];
    }

    $GAMELOG = \@t;
    # archive
    my $d = "$ROOT/data/logs";
    mkdir $d unless -d $d;
    my $n = "$d/game_" . strftime("%m%d_%H%M", localtime) . ".log";
    if (open(my $w, '>', $n)) { print $w @t; close $w; say_(''); say_("  copy: $n") }
} else { say_("  no log at $LOG") }

# ---------- crash log ----------
# THE MOST IMPORTANT FINDING OF THE HARNESS: the "unexpected token" message with
# the load path, file name, line number and the token marked with << DOES NOT go
# to game.log. It sits in log/minidumps/*.crash.mdmp.log. Because of that, the
# strongest probe there is stayed out of the report for a long time.
hdr("CRASH LOG (minidumps)");
my @crashlog;
if (opendir(my $dh, $DUMPS)) {
    my @f = sort { (stat "$DUMPS/$a")[9] <=> (stat "$DUMPS/$b")[9] }
            grep { /\.crash\.mdmp\.log$/ } readdir $dh;
    closedir $dh;
    if (@f) {
        my $last = "$DUMPS/$f[-1]";
        my @s = stat $last;
        say_(sprintf("  newest: %s", $f[-1]));
        say_(sprintf("  from %s, %d B, files in total: %d",
             strftime("%Y-%m-%d %H:%M", localtime $s[9]), $s[7], scalar @f));

        # Crash files stay forever, so "the newest" may be a week old. Without
        # this check every report would show a probe hit from a long-finished
        # session as if it had just happened. A crash from the CURRENT session
        # also ends game.log - their modification times are close.
        my $log_mtime = -f $LOG ? (stat $LOG)[9] : 0;
        if ($log_mtime && abs($s[9] - $log_mtime) > 120) {
            say_("  OLD - from an earlier session, not the one that wrote game.log.");
            say_("  Its probes are skipped.");
        } elsif (open(my $h, '<', $last)) { @crashlog = <$h>; close $h }

        my $d = "$ROOT/data/logs";
        mkdir $d unless -d $d;
        my $n = "$d/crash_" . strftime("%m%d_%H%M", localtime $s[9]) . ".log";
        # copy the file, not @crashlog - for an old crash the array is empty
        unless (-f $n) {
            require File::Copy;
            File::Copy::copy($last, $n) and say_("  copy: $n");
        }
    } else { say_("  no crash files (good)") }
} else { say_("  no folder $DUMPS") }

# ---------- probes ----------
# A section of its own, because these are the only entries that mean "the code
# GOT HERE". The rest of the log says what broke; probes say what ran.
# Blocks to paste: snippets/probes.inc. Patterns: GOH::Probes - the same ones
# lab.pl uses.
hdr("PROBES");
my $hits = 0;
for my $src (['game.log', $GAMELOG], ['crash.mdmp.log', \@crashlog]) {
    my ($from, $lines) = @$src;
    next unless @$lines;
    for my $t (GOH::Probes::scan($lines)) {
        $hits += $t->{count};
        say_('');
        say_(sprintf("  [%s] %d x  in %s  - %s", $t->{name}, $t->{count}, $from, $t->{means}));
        say_("    $_") for @{ $t->{context} };
    }
}
say_('');
say_($hits ? "  TOTAL probe hits: $hits"
           : "  no probe fired - either none is wired in, or the code DOES NOT GET THERE");

close $R;
print "\n\nsaved: $OUT\n";
