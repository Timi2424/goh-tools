#!/usr/bin/perl
# preflight.pl - check the files of a mod BEFORE launching the game
#
#   perl tools/preflight.pl [--mod <workshop id|folder>] [--package <folder>]
#
# Catches mistakes that otherwise ended in a crash or a lost battle:
#   - unbalanced braces, glued }{"name" lines
#   - unsubstituted macro parameters  (%crew8 -> crash)
#   - {spawn "X"} with no entity X     (-> crash: can't spawn -> null)
#   - wrong number of crewN for squad_vehicleN
#   - action or term names the engine does not know (-> silence or crash)
#   - .ext/.def keys that appear nowhere in the game (-> crash on load)
#   - line endings changed against the original in the pak
#   - files in the mod that are not in your release package
#   - the game or the editor still running (mods mount at start-up)
#
# "Your" files are the loose files in <mod>/resource (paks are the mod's own
# release and are not checked), minus the preflight_ignore patterns; lab
# missions (lab_prefix) are always yours.
#
# Settings (env GOH_<KEY> or goh-tools.conf): mod, package_dir, preflight_ignore
# (comma list of regexes on the path relative to resource/), lab_prefix,
# own_pak_prefix (default zz_).

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Config;
use GOH::Script;
use GOH::Pak;
use GOH::Util qw(slurp walk_files is_running usage_exit);

my $USAGE = <<'U';
usage: perl tools/preflight.pl [--mod <workshop id|folder>] [--package <folder>]

Checks the loose files of a mod before you start the game: braces, macro
parameters, spawned entities, crew counts, action/term names against the
dictionary from the binary, .ext/.def keys against the game corpus, line
endings, differences from your release package, and whether the game runs.
Defaults come from goh-tools.conf (mod, package_dir). Exit code 1 on errors.
U
my %opt;
while (@ARGV) {
    my $a = shift @ARGV;
    if    ($a =~ /^(-h|--help)$/) { usage_exit($USAGE, 0) }
    elsif ($a eq '--mod')         { $opt{mod} = shift @ARGV }
    elsif ($a eq '--package')     { $opt{package} = shift @ARGV }
    else                          { print STDERR "unknown argument: $a\n\n"; usage_exit($USAGE, 2) }
}

my $GAME = GOH::Config::require_game_dir();
my $MOD  = GOH::Config::mod_dir($opt{mod});
die "no mod given: use --mod <workshop id|folder> or set 'mod' in goh-tools.conf\n" unless $MOD;
die "mod folder not found: $MOD\n" unless -d "$MOD/resource";
my $PKG  = GOH::Config::norm_path($opt{package} // GOH::Config::get('package_dir'));
my $DICT = GOH::Config::root() . '/data/dictionary/tables.txt';
my $LAB  = GOH::Config::get('lab_prefix');
my $OWN  = GOH::Config::get('own_pak_prefix', 'zz_');
my @IGNORE = map { qr/$_/i } grep { length } split /\s*,\s*/, GOH::Config::get('preflight_ignore', '');

my ($err, $warn) = (0, 0);
sub bad   { print "  ERROR $_[0]\n"; $err++ }
sub warn_ { print "  warn  $_[0]\n"; $warn++ }
sub ok    { print "  ok    $_[0]\n" }
sub short { my $p = shift; $p =~ s{^\Q$MOD\E/resource/}{}; $p }

# ---------- collect the mod's loose files ----------
my @loose = map { "$MOD/resource/$_" } grep { !/\.pak$/i } walk_files("$MOD/resource");
my $is_lab = sub { defined $LAB && length $LAB && $_[0] =~ m{/\Q$LAB\E[^/]*\.mi$}i };
my @mine = grep {
    my $rel = short($_);
    $is_lab->($_) || !grep { $rel =~ $_ } @IGNORE
} @loose;
my @lab = grep { $is_lab->($_) } @mine;

print "mod: $MOD\n";
print "=== loose files in the mod: ", scalar @loose, " (yours: ", scalar @mine,
      (@lab ? ", lab missions: " . scalar @lab : ''), ") ===\n\n";

# ---------- 1. braces and glued lines ----------
# All the logic is in GOH::Script::check_text - the same that tools/check-file.pl
# runs from shell scripts. Comments are cut first; the glued }{"name" line is
# looked for separately, because it balances and the parser silently swallows
# the whole block.
print "--- braces and glued lines ---\n";
my $n_err = 0;
for my $f (@mine) {
    next unless $f =~ /\.(inc|set|reg|ext|pattern|def|mi)$/i;
    my $n = short($f);
    for my $p (GOH::Script::check_text(slurp($f))) {
        my $where = $p->{line} ? "$n:$p->{line}" : $n;
        if ($p->{level} eq 'error') { bad "$where  $p->{msg}"; $n_err++ }
        else                        { warn_ "$where  $p->{msg}" }
    }
}
ok "all balanced, no glued lines" unless $n_err;

# ---------- 2. unsubstituted macro parameters ----------
print "\n--- unsubstituted macro parameters ---\n";
my $m = 0;
for my $f (@mine) {
    next unless $f =~ /units.*\.set$/i;
    open(my $h, '<', $f) or next;
    while (my $l = <$h>) {
        next unless $l =~ /\{content|crew\d|%\w+/;
        while ($l =~ /(%(?:crew|side|period|vehicle|min_stage|max_stage|cw|cp)\d*)/g) {
            bad short($f) . "  unsubstituted $1";
            $m++;
        }
    }
    close $h;
}
ok "none" unless $m;

# ---------- 3. squad_vehicleN arity ----------
print "\n--- crewN count vs squad_vehicleN ---\n";
my $a = 0;
for my $f (@mine) {
    next unless $f =~ /units.*\.set$/i;
    open(my $h, '<', $f) or next;
    while (my $l = <$h>) {
        next unless $l =~ /"squad_vehicle(\d+)"/;
        my $need = $1;
        my $have = () = $l =~ /crew\d+\(/g;
        if ($have < $need) {
            bad short($f) . "  squad_vehicle$need has only $have crews (needs $need) - unsubstituted %crew = CRASH";
            $a++;
        }
    }
    close $h;
}
ok "consistent" unless $a;

# ---------- 4. {spawn "X"} -> does entity X exist? ----------
print "\n--- entities used by spawn ---\n";
my %known;
for my $dir ("$GAME/resource/entity", "$MOD/resource/entity") {
    opendir(my $dh, $dir) or next;
    for my $pak (map { "$dir/$_" } grep { /\.pak$/i } readdir $dh) {
        for my $n (eval { GOH::Pak::list_files($pak) }) {
            $known{$1} = 1 if $n =~ m{([A-Za-z0-9_]+)\.def$};
            $known{$1} = 1 while $n =~ m{/([A-Za-z0-9_]+)(?=/)}g;    # entity folders
        }
    }
    closedir $dh;
}
for my $f (@loose) { $known{$1} = 1 if $f =~ m{/entity/.*?([A-Za-z0-9_]+)\.def$}i }
GOH::Pak::close_all();
my $s = 0;
for my $f (@mine) {
    next unless $f =~ /\.inc$/i;
    open(my $h, '<', $f) or next;
    while (my $l = <$h>) {
        while ($l =~ /\{spawn\s+"([^"]+)"/g) {
            my $e = $1;
            next if $e =~ m{^mp/};                       # breeds - a separate matter
            next if $e =~ /^%/;                          # macro parameter
            next if $known{$e};
            warn_ short($f) . "  spawn \"$e\" - no .def entity found (the index may be incomplete - CHECK BY HAND, a missing entity = crash)";
            $s++;
        }
    }
    close $h;
}
ok "every one has an entity" unless $s;

# ---------- 5. action and term names vs the dictionary from the binary ----------
# The engine does not check whether an action or term name exists: a typo ends in
# silence, a log line or a null dereference. The dictionary from pe/dictionary.pl
# is the only place where these names are listed - holding the files against it
# catches that before the battle.
#
# Each grammar is checked against its own registry, not against the whole file.
# A flat set let the non-existent term "1.time" through, because Lua tables in
# the same dump have os.time - details in GOH::Script::%REGISTRIES.
print "\n--- action and term names vs the dictionary from the binary ---\n";
my $entries = GOH::Script::load_dictionary($DICT);
if (!$entries) {
    warn_ "no dictionary (build it: perl pe/dictionary.pl <exe> gen data/dictionary) - name check skipped";
} else {
    my %reg = map { $_ => GOH::Script::names_for($entries, $_) } keys %GOH::Script::REGISTRIES;
    my $z = 0;
    for my $f (@mine) {
        next unless $f =~ /\.(mi|inc|set)$/i;
        my $txt = slurp($f);
        my $u = GOH::Script::usages($txt);
        my $nl;
        for my $use (@{ $u->{uses} }) {
            next if $reg{ $use->{kind} }{ $use->{name} };
            # the line index is built only on the first hit - a clean file costs nothing
            $nl ||= GOH::Script::line_index($txt);
            my $what = $use->{kind} eq 'mi_term' ? 'condition term' : 'action';
            bad short($f) . ':' . GOH::Script::line_of($nl, $use->{off})
                . "  $what \"$use->{name}\" - the engine knows no such name";
            $z++;
        }
    }
    ok sprintf("every name is in the engine's registries (%d known)",
               scalar keys %{ GOH::Script::all_names($entries) }) unless $z;
}

# ---------- 5b. .ext / .def keys vs game files ----------
# The TravelAltitude class of bug: a name from the binary written as a .ext key,
# crash while loading the campaign. The dictionary does not catch it - the
# tables in .rdata mix the scripting API with data-file keys. We compare with the
# index of the game corpus.
#
# A key that appears NOWHERE in the game is a hard error. Measured, not assumed:
# on 12 real .ext/.def files zero false "missing", and the file rebuilt from the
# crash points exactly at TravelAltitude and MaxAltitude (the second one the
# engine would have found on the next run). Another file type or another case is
# only a warning - {altitude} appears in the game only in .mi, and in a .ext it
# loaded without trouble.
print "\n--- .ext/.def keys vs game files ---\n";
require GOH::Corpus;
my @data = grep { /\.(ext|def)$/i } @mine;
if (!@data) {
    ok "no .ext/.def files of yours";
} elsif (!GOH::Corpus::has_index()) {
    warn_ "no corpus index - skipped (build it: perl tools/context.pl --refresh, a few minutes)";
} else {
    my ($kb, $ku) = (0, 0);
    for my $f (@data) {
        my ($ext) = $f =~ /\.(\w+)$/;
        for my $p (GOH::Corpus::check_keys(slurp($f), $ext)) {
            my $msg = short($f) . ":$p->{line}  {$p->{name}}  $p->{msg}";
            if ($p->{level} eq 'missing') { bad $msg; $kb++ } else { warn_ $msg; $ku++ }
        }
    }
    warn_ "the corpus is older than the paks - refresh: perl tools/context.pl --refresh"
        if GOH::Corpus::stale_paks();
    ok sprintf("%d file(s), every key appears in the game files", scalar @data) unless $kb || $ku;
}

# ---------- 6. line endings vs the original in a pak ----------
print "\n--- line endings vs the version in the paks ---\n";
my $c = 0;
my @orig_paks = grep { -f } ("$MOD/resource/gamelogic.pak", "$MOD/resource/map/multi.pak",
                             "$GAME/resource/gamelogic.pak", "$GAME/resource/map/multi.pak");
for my $f (@mine) {
    my $rel = short($f);
    next unless $rel =~ /\.(inc|set)$/i;
    my $orig;
    for my $pak (@orig_paks) {
        my $entry = $rel;
        $entry =~ s{^map/}{} if $pak =~ m{/map/multi\.pak$};
        next unless eval { GOH::Pak::has_file($pak, $entry) };
        $orig = eval { GOH::Pak::read_file($pak, $entry) };
        last if defined $orig;
    }
    next unless defined $orig && length $orig;
    my $o_crlf = $orig =~ /\r\n/ ? 1 : 0;
    my $c_crlf = slurp($f) =~ /\r\n/ ? 1 : 0;
    if ($o_crlf != $c_crlf) {
        warn_ "$rel  line endings differ from the original ("
            . ($o_crlf ? 'CRLF' : 'LF') . ' in the pak, ' . ($c_crlf ? 'CRLF' : 'LF') . ' here)';
        $c++;
    }
}
GOH::Pak::close_all();
ok "consistent" unless $c;

# ---------- 7. mod vs release package ----------
print "\n--- mod vs release package ---\n";
if (!$PKG) {
    ok "no package_dir set - skipped";
} elsif (-d $PKG) {
    my @pkg = walk_files($PKG);
    my %inpkg = map { $_ => 1 } @pkg;
    my %lab = map { $_ => 1 } @lab;
    my @extra = grep { !$inpkg{$_} } map { short($_) } grep { !$lab{$_} } @mine;
    if (@extra) {
        warn_ "files outside the package (experiments): " . scalar @extra;
        print "          $_\n" for @extra;
    } else { ok "mod == package, no experiments left" }
    # Lab missions are outside the package too, but that is not a leak: they are
    # separate editor missions on a test map that nobody else gets. Counted
    # separately so they do not drown out the real ones.
    ok "lab: " . scalar(@lab) . " mission(s) - outside the package, harmless" if @lab;
    for my $rel (@pkg) {
        my $pa = "$PKG/$rel";
        my $mb = "$MOD/resource/$rel";
        if (!-f $mb) {
            # Files under map/ do not work loose - an entry included from inside a
            # pak is looked up in the same pak. Those live in your own pak.
            if ($rel =~ m{^map/} && in_own_pak($rel)) {
                ok "$rel  in your own ${OWN}*.pak (loose files do not work under map/)";
            } else { bad "missing from the mod: $rel" }
        }
        elsif (slurp($pa) ne slurp($mb)) { warn_ "differs from the package: $rel" }
    }
} else { warn_ "package folder not found: $PKG" }

# Is the path inside one of your own paks in resource/map/ (prefix own_pak_prefix)?
sub in_own_pak {
    my $rel = shift;
    (my $inner = $rel) =~ s{^map/}{};
    for my $p (glob "'$MOD/resource/map/$OWN*.pak'") {
        return 1 if eval { GOH::Pak::has_file($p, $inner) };
    }
    return 0;
}

# ---------- 8. is the game running? ----------
# The editor counts too: it is the same game with the same mods.
print "\n--- game process ---\n";
if    (is_running('call_to_arms_ed.exe')) { warn_ "THE EDITOR IS RUNNING - mod changes are not loaded until the next start" }
elsif (is_running('call_to_arms.exe'))    { warn_ "THE GAME IS RUNNING - changes are not loaded, mods mount at start-up" }
else { ok "game closed, good to launch" }

print "\n", "=" x 52, "\n";
printf "errors: %d    warnings: %d\n", $err, $warn;
print $err ? ">>> DO NOT LAUNCH, fix the errors\n" : ">>> good to test\n";
exit($err ? 1 : 0);
