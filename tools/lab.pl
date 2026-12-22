#!/usr/bin/perl
# lab.pl - the lab loop: the mission editor instead of a full Conquest run
#
#   perl tools/lab.pl start [--mods <list>] [-- <editor options>]
#                                        check + install + mods + marker + launch the editor
#   perl tools/lab.pl mods <list>        only set the active mods (game must be closed!)
#   perl tools/lab.pl reload             check + install + new marker
#   perl tools/lab.pl result             what happened since the last marker
#   perl tools/lab.pl status             is the editor running, when was the marker
#   perl tools/lab.pl stop               close the editor (politely, like the X button)
#
# MOD LIST: comma-separated names, exactly as game.log shows them at
# "Mod: activate". A Workshop mod is "mod_<id>", a local mod is its folder name
# in <game>/mods.
#   --mods mod_3359417100             one Workshop mod
#   --mods mod_3359417100,lab_vfs     a Workshop mod + a local mod
#   --mods ""                         everything off
#
# The list lives in profiles/<id>/options.set, in the {mods} block. The game
# writes that file on EXIT, so we only touch it while the game is closed -
# otherwise it overwrites our change with its own state. That is why "mods" and
# "start" refuse to work while anything is running.
#
# DIVISION OF LABOUR
# The assistant edits the mission and reads the results; the human clicks in the
# editor. The tool does not drive the game: there is nothing to click windows
# with, and taking screenshots from PowerShell is (rightly) blocked by Windows
# Defender.
#
# One iteration:
#   assistant: a fix, then  lab.pl reload
#   human:     in the editor  mission title -> Reload -> Start;  PrintScreen at the interesting moment
#   assistant: lab.pl result  -> probes from the log, crash, screenshots since the marker
#
# The game takes the screenshots itself (PrintScreen -> screenshots/). A DirectX
# capture always comes out right, and whoever is watching picks the moment.
#
# MARKER: reload records the size of game.log and the time. result reads only
# what came after - otherwise every result would mix runs. When the log is
# shorter than at the marker, the editor was restarted and we read all of it.
#
# Settings (env GOH_<KEY> or goh-tools.conf):
#   lab_dir      folder with your lab missions            (checked before each run)
#   lab_install  command that checks + installs them      default: <lab_dir>/install.sh
#   lab_map, lab_mission   only used in the on-screen instructions
#   probe_codes  table of waypoint read-out codes          default: <lab_dir>/probe-codes.tsv

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Config;
use GOH::Probes;
use GOH::Util qw(is_running win_path usage_exit);
use POSIX qw(strftime);

my $USAGE = <<'U';
usage: perl tools/lab.pl <command> [options]

  start [--mods <list>] [-- <editor options>]   check + install lab missions, set mods,
                                                put a marker, launch the mission editor
  mods <list>                                   set the active mods (game must be closed)
  reload                                        check + install + new marker
  result                                        log, probes, crash and screenshots since the marker
  status                                        editor/game/Steam running? marker time
  stop                                          ask the editor to close (like the X button)

Mod list: comma-separated names as game.log shows them ("mod_<workshop id>" or a
local mod folder name); "" turns every mod off. Configure lab_dir, lab_install
and probe_codes in goh-tools.conf.
U

my $ROOT   = GOH::Config::root();
my $STATE  = "$ROOT/data/lab";
my $MARK   = "$STATE/marker.txt";
my $RESULT = "$STATE/result.txt";

my ($cmd, @arg) = @ARGV;
$cmd //= 'status';
usage_exit($USAGE, 0) if $cmd =~ /^(-h|--help|help)$/;
# Polish command names from before 0.1.0 still work.
my %ALIAS = (mody => 'mods', przeladuj => 'reload', wynik => 'result', stan => 'status');
$cmd = $ALIAS{$cmd} // $cmd;

my $GAME   = GOH::Config::game_dir() // '';
my $EXE_ED = "$GAME/binaries/x64/call_to_arms_ed.exe";
my $USER   = GOH::Config::user_dir() // '';
my $LOG    = "$USER/log/game.log";
my $DUMPS  = "$USER/log/minidumps";
my $SHOTS  = "$USER/screenshots";

my $LABDIR  = GOH::Config::norm_path(GOH::Config::get('lab_dir'));
my $INSTALL = GOH::Config::get('lab_install');
if (!$INSTALL && $LABDIR) {
    ($INSTALL) = map { "bash \"$LABDIR/$_\"" } grep { -f "$LABDIR/$_" } qw(install.sh zainstaluj.sh);
}
my $CODES = GOH::Config::get('probe_codes') // ($LABDIR ? "$LABDIR/probe-codes.tsv" : undef);
$CODES = "$ROOT/$CODES" if $CODES && $CODES !~ m{^(?:/|[A-Za-z]:)};

mkdir "$ROOT/data" unless -d "$ROOT/data";
mkdir $STATE unless -d $STATE;

# ---------- helpers ----------
sub read_marker {
    for my $f ($MARK, "$STATE/znacznik.txt") {     # znacznik.txt: name before 0.1.0
        open my $h, '<', $f or next;
        my %z = map { chomp; split /=/, $_, 2 } grep { /=/ } <$h>;
        close $h;
        $z{time} //= $z{czas};
        return \%z if defined $z{time};
    }
    return;
}

sub options_file {
    my $dir = "$USER/profiles";
    opendir my $d, $dir or return;
    my @p = grep { -f "$dir/$_/options.set" } grep { !/^\./ } readdir $d;
    closedir $d;
    return unless @p;
    # with several profiles take the most recently touched one
    my @s = sort { -M "$dir/$a/options.set" <=> -M "$dir/$b/options.set" } @p;
    "$dir/$s[0]/options.set";
}

# Rewrites the {mods} block in options.set. Empty list = everything off.
sub set_mods {
    my @want = @_;
    my $file = options_file();
    unless ($file) { print "  mods: options.set not found - skipped\n"; return 1 }

    open my $h, '<:raw', $file or do { print "  mods: $file: $!\n"; return 0 };
    my $text = do { local $/; <$h> };
    close $h;

    my $eol = $text =~ /\r\n/ ? "\r\n" : "\n";
    my ($indent) = $text =~ /^([ \t]*)\{mods\b/m;
    $indent = "\t" unless defined $indent;

    my $entries = join '', map { "$indent\t\"$_:0\"$eol" } @want;
    my $block   = "$indent\{mods$eol$entries$indent\}";

    if ($text =~ /^[ \t]*\{mods\b.*?^[ \t]*\}/ms) {
        $text =~ s/^[ \t]*\{mods\b.*?^[ \t]*\}/$block/ms;
    } else {
        # no block yet - add it before the last brace of the file
        $text =~ s/(\}\s*)\z/$block$eol$1/s;
    }

    open my $w, '>:raw', $file or do { print "  mods: $file: $!\n"; return 0 };
    print $w $text;
    close $w;
    print "  mods: ", (@want ? join(', ', @want) : 'all off'), "\n";
    1;
}

sub check_and_install {
    print "--- check and install the lab missions ---\n";
    unless ($LABDIR) {
        print "  no lab_dir configured - nothing to install (set lab_dir in goh-tools.conf)\n";
        return 1;
    }
    if ($INSTALL) {
        # the install script is expected to run tools/check-file.pl and copy
        # nothing when there is an error
        return 0 if system($INSTALL);
    } else {
        print "  no install script (lab_install / $LABDIR/install.sh) - only checking\n";
        my $rc = system($^X, "$FindBin::RealBin/check-file.pl", glob("'$LABDIR/*.mi'"));
        return 0 if $rc;
    }
    # Action and term names against the dictionary - the same check as preflight.
    # A mission with an unknown action name is silence at best, a crash at worst.
    my $dict = "$ROOT/data/dictionary/tables.txt";
    unless (-f $dict) { print "  dictionary: none (pe/dictionary.pl gen) - skipped\n"; return 1 }
    my $out = `"$^X" "$FindBin::RealBin/check-dictionary.pl" "$dict" "$LABDIR" 2>&1`;
    my ($res) = $out =~ /^(RESULT:.*)$/m;
    print "  dictionary: ", ($res // 'no result'), "\n";
    if ($?) { print $out; return 0 }
    1;
}

sub put_marker {
    my $size = -f $LOG ? -s $LOG : 0;
    open my $w, '>', $MARK or die "$MARK: $!";
    print $w "time=", time, "\nlog=$size\n";
    close $w;
    unlink "$STATE/znacznik.txt";
    printf "--- marker: %s, game.log %d B ---\n", strftime('%H:%M:%S', localtime), $size;
}

# Waypoint read-out codes: "Waypoint PPNNNN not found" -> description + N.
# File format: prefix <TAB> description [<TAB> text when NNNN = 9999]
sub load_codes {
    my %c;
    return \%c unless $CODES && open my $h, '<', $CODES;
    while (<$h>) {
        s/\r?\n$//;
        next if /^\s*(#|$)/;
        my ($pre, $what, $none) = split /\t+/;
        next unless defined $what && $pre =~ /^\d\d$/;
        $c{$pre} = [ $what, $none ];
    }
    close $h;
    \%c;
}

# ---------- commands ----------
# --mods comes out of @arg before the rest goes to the editor as its options
my ($mods_given, @mods) = (0);
{
    my @rest;
    while (@arg) {
        my $a = shift @arg;
        if ($a eq '--mods' || $a eq '--mody') {
            $mods_given = 1;
            my $v = shift @arg;
            @mods = grep { length } split /[,\s]+/, (defined $v ? $v : '');
        } else {
            push @rest, $a;
        }
    }
    @arg = @rest;
}

if ($cmd eq 'mods') {
    for my $exe ('call_to_arms.exe', 'call_to_arms_ed.exe') {
        next unless is_running($exe);
        print "ERROR: $exe is running - it writes options.set on exit and would overwrite the change.\n";
        exit 1;
    }
    set_mods($mods_given ? @mods : grep { length } split /[,\s]+/, join(',', @arg)) or exit 1;
    print ">>> mods set, you can launch\n";
    exit 0;
}

if ($cmd eq 'start') {
    GOH::Config::require_game_dir();
    if (is_running('call_to_arms.exe')) {
        print "ERROR: the game is running (call_to_arms.exe). Close it - mods mount at start-up.\n";
        exit 1;
    }
    if (is_running('call_to_arms_ed.exe')) {
        print "the editor is already running - doing a reload only\n";
        $cmd = 'reload';
    } else {
        print "NOTE: Steam is not running - the editor may not start\n" unless is_running('steam.exe');
        check_and_install() or do { print "\n>>> NOT LAUNCHING, fix the errors\n"; exit 1 };
        if ($mods_given) {
            set_mods(@mods) or do { print "\n>>> NOT LAUNCHING, could not set the mods\n"; exit 1 };
        }
        put_marker();
        shift @arg if @arg && $arg[0] eq '--';
        my @ps = ('-FilePath', "'" . win_path($EXE_ED) . "'",
                  '-WorkingDirectory', "'" . win_path("$GAME/binaries/x64") . "'");
        push @ps, '-ArgumentList', "'" . join(' ', @arg) . "'" if @arg;
        system('powershell.exe', '-NoProfile', '-Command', "Start-Process @ps");
        my $map = GOH::Config::get('lab_map', 'your test map');
        my $mis = GOH::Config::get('lab_mission', 'your lab mission');
        print "\n>>> editor launched", (@arg ? " with options: @arg" : ''), "\n";
        print "  1. mod options: the mods you test are enabled",
              ($mods_given ? " - set by --mods\n" : "\n");
        print "  2. map: $map\n";
        print "  3. mission title (top line) -> Load other mission -> $mis\n";
        print "  4. Start (bottom right corner)\n";
        print "  PrintScreen at the interesting moment - the screenshot goes into the result\n";
        exit 0;
    }
}

if ($cmd eq 'reload') {
    check_and_install() or do { print "\n>>> DO NOT RELOAD, fix the errors\n"; exit 1 };
    put_marker();
    # After Stop the editor goes back to ITS OWN copy of the mission
    # (editor_last_mission.scn) - without Reload the changes on disk do not get
    # in. Reload reads the file (verified: "Reloading mission ..." followed by
    # entries from /map/.../<mission>.mi).
    print "\n>>> in the editor: Stop (if running) -> F3 -> mission title -> Reload -> START\n";
    print "    START is the green button in the top left corner\n";
    print "    (first time in a session: instead of Reload - Load other mission)\n";
    exit 0;
}

if ($cmd eq 'result') {
    my $z = read_marker() or do { print "no marker - run first: lab.pl reload\n"; exit 1 };
    my @out;
    my $p = sub { push @out, @_ };
    $p->(sprintf "RESULT since the marker %s (%d s ago)\n",
         strftime('%H:%M:%S', localtime $z->{time}), time - $z->{time});
    $p->(sprintf "editor: %s\n", is_running('call_to_arms_ed.exe') ? 'running' : 'NOT RUNNING');

    # --- game.log since the marker ---
    my @new;
    if (-f $LOG) {
        my $size = -s $LOG;
        my $from = $z->{log} // 0;
        my $restart = $size < $from;
        $from = 0 if $restart;
        open my $h, '<:raw', $LOG or die "$LOG: $!";
        seek $h, $from, 0;
        local $/ = "\n";
        @new = <$h>;
        close $h;
        $p->(sprintf "\ngame.log: %d new lines%s, modified %s\n", scalar @new,
             ($restart ? ' (log shorter than at the marker - editor restarted, reading all of it)' : ''),
             strftime('%H:%M:%S', localtime((stat $LOG)[9])));
        $p->("  NOTE: the log has not changed since the marker - was Start really clicked?\n")
            if (stat $LOG)[9] < $z->{time};
        my @crash = grep { /\*{5} Exception/ } @new;
        $p->("  CRASH in game.log: " . scalar(@crash) . "\n") if @crash;

        # Stages of a run. The first run showed that "mission loaded" and "mission
        # started" are two different things: Load said "ok", Start was never
        # clicked - and without telling them apart the result looked like silent
        # probes.
        my ($loaded) = map { /Loading mission '([^']+)'/ ? $1 : /Reloading mission/ ? 'Reload' : () } @new;
        my $started  = grep { /Enter game mode/ } @new;
        $p->("  mission loaded : " . ($loaded // 'NO') . "\n");
        $p->("  mission started: " . ($started ? 'yes' : 'NO - click START (green, top left)') . "\n");
        # "Local string not found" for a timer title is logged when the mission
        # LOADS, for all timers at once (including switch branches that can never
        # run together). It proves the file reached the engine - not that the
        # trigger ran.
        my $titles = grep { /Local string not found - "(?:goh_probe|hf_)/ } @new;
        $p->("  timer titles loaded: $titles (that is parsing, not execution)\n") if $titles;

        # Where the editor took the mission from. The second run showed the trap:
        # after Stop the editor restores ITS OWN copy (profiles/<id>/
        # editor_last_mission.scn, saved at Start), not the file on disk. Your
        # changes do not get in at all, and the result looks right - the probes
        # hit, only from the old version.
        # What counts is the LAST load in the window: one run can have both the
        # copy (after Stop) and the file (after Reload). And it is the load BEFORE
        # the last Start: after Stop the editor restores the copy again and logs
        # that, so "last in the log" says what is loaded now, not what really ran.
        my ($last_start) = grep { $new[$_] =~ /Enter game mode/ } reverse 0 .. $#new;
        my @before = defined $last_start ? @new[0 .. $last_start] : @new;
        my ($source) = map { m{\(@/profiles/[^)]*editor_last_mission\.scn} ? 'copy'
                           : m{\(/map/[^)]*\.mi,}                         ? 'file' : () } reverse @before;
        if (($source // '') eq 'copy') {
            $p->("  !!! MISSION FROM THE EDITOR'S COPY (editor_last_mission.scn), NOT FROM THE FILE\n");
            $p->("      Your changes did NOT get in. In the editor: Stop -> F3 -> title -> Reload -> START\n");
        } elsif (($source // '') eq 'file') {
            $p->("  mission from the file - your changes are in\n");
        }
    } else { $p->("\nno game.log at $LOG\n") }

    # --- crash since the marker ---
    my @crashlog;
    if (opendir(my $dh, $DUMPS)) {
        my @f = grep { /\.crash\.mdmp\.log$/ && (stat "$DUMPS/$_")[9] >= $z->{time} } readdir $dh;
        closedir $dh;
        for my $f (sort @f) {
            $p->("\nCRASH since the marker: " . win_path("$DUMPS/$f") . "\n");
            open my $h, '<', "$DUMPS/$f" or next;
            push @crashlog, <$h>;
            close $h;
        }
    }

    # --- probes ---
    $p->("\n--- probes ---\n");
    my $hits = 0;
    for my $src (['game.log', \@new], ['crash', \@crashlog]) {
        my ($from, $w) = @$src;
        next unless @$w;
        for my $t (GOH::Probes::scan($w)) {
            $hits += $t->{count};
            $p->(sprintf "  [%s] %d x in %s - %s\n", $t->{name}, $t->{count}, $from, $t->{means});
            $p->("      $_\n") for @{ $t->{context} };
        }
    }
    $p->("  none - HUD probes (timer) are only visible on a screenshot\n") unless $hits;

    # Reading a number through a waypoint number: PPNNNN, where PP says what is
    # measured and NNNN is the value (9999 = nothing caught). A timer turned out
    # to be a poor display (it counts down, "11" is gone after 11 s). The table
    # of prefixes is yours: probe_codes (see examples/).
    my $codes = load_codes();
    if (%$codes) {
        my $pre = join '|', map { quotemeta } sort keys %$codes;
        my %seen;
        for (@new) { $seen{"$1$2"}++ if /Waypoint ($pre)(\d{4}) not found/ }
        for my $k (sort keys %seen) {
            my ($pp, $n) = (substr($k, 0, 2), substr($k, 2) + 0);
            my ($what, $none) = @{ $codes->{$pp} };
            my $desc = $n != 9999 ? "$what $n"
                     : defined $none ? "$what $none"
                     : "$what NONE - the selector caught nobody";
            $p->(sprintf "  READING: %s  (%d x)\n", $desc, $seen{$k});
        }
    }

    # --- screenshots since the marker ---
    $p->("\n--- screenshots (PrintScreen) since the marker ---\n");
    my @shots;
    if (opendir(my $dh, $SHOTS)) {
        @shots = sort grep { /\.(jpg|png|bmp)$/i && (stat "$SHOTS/$_")[9] >= $z->{time} } readdir $dh;
        closedir $dh;
    }
    $p->(@shots ? map { '  ' . win_path("$SHOTS/$_") . "\n" } @shots : "  none\n");

    print @out;
    if (open my $w, '>', $RESULT) { print $w @out; close $w }
    exit 0;
}

if ($cmd eq 'status') {
    my $z = read_marker();
    printf "editor : %s\n", is_running('call_to_arms_ed.exe') ? 'running' : 'not running';
    printf "game   : %s\n", is_running('call_to_arms.exe') ? 'RUNNING' : 'not running';
    printf "steam  : %s\n", is_running('steam.exe') ? 'running' : 'NOT RUNNING';
    printf "marker : %s\n", $z ? strftime('%Y-%m-%d %H:%M:%S', localtime $z->{time}) : 'none';
    printf "lab_dir: %s\n", $LABDIR // '(not set)';
    exit 0;
}

if ($cmd eq 'stop') {
    unless (is_running('call_to_arms_ed.exe')) { print "the editor is not running\n"; exit 0 }
    # CloseMainWindow = like clicking the X: the editor may ask to save. No
    # killing - an unsaved mission would be lost without a question.
    system('powershell.exe', '-NoProfile', '-Command',
           'Get-Process call_to_arms_ed -ErrorAction SilentlyContinue | ForEach-Object { [void]$_.CloseMainWindow() }');
    print "asked the editor window to close - if it asks to save, answer in the window\n";
    exit 0;
}

print STDERR "unknown command '$cmd'\n\n";
usage_exit($USAGE, 2);
