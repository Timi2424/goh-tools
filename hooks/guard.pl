#!/usr/bin/perl
# guard.pl - Claude Code PreToolUse hook: nothing gets written into the game or
# its Workshop mods except through your project's own deploy scripts.
#
#   perl hooks/guard.pl [<project>/guard.conf]        (hook JSON on stdin)
#
# Block = exit code 2 + reason on stderr (Claude Code shows it to the assistant
# and does not run the tool). Anything else - exit code 0.
#
# WHY
# Changes to the game should take one road: project repo -> deploy script that
# knows what was deployed (and, say, records the test run). A manual `cp` into a
# mod folder skips all of that - that is how test runs went missing and how one
# session overwrote and deleted another session's experiment file. On top of that,
# backup copies inside game folders came back from Steam Cloud and broke the game.
#
# WHAT IS BLOCKED
#   Write/Edit/NotebookEdit of a file under a protected path (except exceptions)
#   Bash/PowerShell commands that mention a protected path AND write or delete
#     (cp, mv, rm, tee, >, sed -i, perl -i, Copy-Item, Set-Content, ...), unless
#     they call one of the "allowed" scripts
# Reading (cat, grep, cmp, unzip -p, ls, Read) always passes.
#
# ESCAPE HATCH: a "# guard: <reason>" comment in the command lets it through and
# appends a line to the log (time, reason, command). "# straznik: <reason>" (the
# pre-0.1.0 name) works too.
#
# CONFIG (project file, "key: value" lines, # = comment):
#   protect:  <path>     protected folder (repeatable; added to the defaults)
#   except:   <path>     sub-folder of a protected one where writing is fine
#   allow:    <name>     project script that may be run on protected paths
#   log:      <path>     escape-hatch log (relative = relative to the config file)
#   hint:     <text>     appended to the block message (e.g. how to deploy)
# Polish keys from before 0.1.0 are still read: chronione, wyjatek, dozwolone,
# podpowiedz.
# Without a config: the game install and all of its Workshop content (as found by
# lib/GOH/Config.pm, with the default Steam path as fallback); log in
# ~/.claude/goh-guard.log.

use strict;
use warnings;
use JSON::PP;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use POSIX qw(strftime);

my $DEFAULT_GAME     = 'C:/Program Files (x86)/Steam/steamapps/common/Call to Arms - Gates of Hell';
my $DEFAULT_WORKSHOP = 'C:/Program Files (x86)/Steam/steamapps/workshop/content/400750';

# The guard must never fail open because a library broke: detection is optional.
my ($game, $workshop) = ($DEFAULT_GAME, $DEFAULT_WORKSHOP);
my @detected;
eval {
    require lib;
    lib->import(dirname(abs_path(__FILE__)) . '/../lib');
    require GOH::Config;
    my $g = GOH::Config::game_dir();
    my $w = GOH::Config::workshop_dir();
    push @detected, $g if $g;
    push @detected, $w if $w;
    $game = $g if $g;
    1;
};

my @protect = do { my %s; grep { !$s{lc $_}++ } ("$DEFAULT_GAME/", "$DEFAULT_WORKSHOP/", map { "$_/" } @detected) };
my @except  = do { my %s; grep { !$s{lc $_}++ } ("$DEFAULT_GAME/.claude/", "$game/.claude/") };
my @allow;
my @hints;
my $log = ($ENV{HOME} // $ENV{USERPROFILE} // '.') . '/.claude/goh-guard.log';

my %KEY = (protect => 'protect', chronione => 'protect',
           except  => 'except',  wyjatek   => 'except',
           allow   => 'allow',   dozwolone => 'allow',
           hint    => 'hint',    podpowiedz => 'hint',
           log     => 'log');

if (my $conf = shift @ARGV) {
    if (open my $h, '<', $conf) {
        while (<$h>) {
            s/\r?\n$//;
            next if /^\s*(#|$)/;
            my ($k, $v) = /^\s*(\w+):\s*(.*?)\s*$/ or next;
            my $key = $KEY{lc $k} or next;
            push @protect, $v if $key eq 'protect';
            push @except, $v  if $key eq 'except';
            push @allow, $v   if $key eq 'allow';
            push @hints, $v   if $key eq 'hint';
            $log = ($v =~ m{^(/|[a-z]:)}i ? $v : dirname(abs_path($conf)) . "/$v") if $key eq 'log';
        }
        close $h;
    }
}

# Comparable form: lower case, "/", no drive letter (/c/... and c:/... -> /...).
sub norm {
    my $s = lc shift;
    $s =~ s{\\}{/}g;
    $s =~ s{(?:^|(?<=[\s"'=]))(?:/([a-z])/|([a-z]):/)}{/}g;
    $s;
}
my @P = map { norm($_) =~ s{^/}{}r } @protect;    # no leading "/" - matches inside a command
my @X = map { norm($_) =~ s{^/}{}r } @except;

sub block {
    my $msg = shift;
    $msg .= "\n" . join("\n", @hints) if @hints;
    print STDERR "GUARD (goh-tools/hooks/guard.pl): $msg\n";
    exit 2;
}

my $in = do { local $/; <STDIN> } // '';
my $j = eval { decode_json($in) } or exit 0;      # not our format - stay out of the way
my $tool = $j->{tool_name} // '';
my $ti   = $j->{tool_input} // {};

if ($tool eq 'Write' || $tool eq 'Edit' || $tool eq 'NotebookEdit') {
    my $p = norm($ti->{file_path} // $ti->{notebook_path} // '');
    exit 0 if grep { index($p, $_) >= 0 } @X;
    block("direct write under a protected path: " . ($ti->{file_path} // $ti->{notebook_path}) . "\n"
        . "Make the change in the project repo and deploy it with the project's script. "
        . "No backup copies inside game folders.")
        if grep { index($p, $_) >= 0 } @P;
    exit 0;
}

if ($tool eq 'Bash' || $tool eq 'PowerShell') {
    my $raw = $ti->{command} // '';
    my $cmd = norm($raw);
    my $rest = $cmd;
    for my $x (@X) { $rest =~ s/\Q$x\E\S*//g }     # exceptions (e.g. the game's .claude) do not count
    exit 0 unless grep { index($rest, $_) >= 0 } @P;

    my $writes = qr{(?:^|[\s;&|(])(?:cp|mv|rm|rmdir|install|rsync|tee|truncate|touch|mkdir|ln|unzip\s+-o)\s
                   |\b(?:sed|perl)\s+(?:-\w+\s+)*-\w*i
                   |\b(?:copy-item|move-item|remove-item|set-content|add-content|out-file|new-item|rename-item)\b}xi;
    # a redirection counts only when its TARGET is under a protected path
    my $redirect = 0;
    while ($rest =~ /(?<![0-9&])>>?\s*("[^"]*"|'[^']*'|[^\s&|;]+)/g) {
        my $target = $1;
        $redirect = 1 if grep { index($target, $_) >= 0 } @P;
    }
    exit 0 unless $redirect || $rest =~ $writes;
    for my $a (@allow) { exit 0 if index($cmd, lc $a) >= 0 }

    if ($raw =~ /#\s*(?:guard|straznik):\s*(\S.*)$/m) {
        my $reason = $1;
        if (open my $w, '>>', $log) {
            print $w strftime('%Y-%m-%d %H:%M:%S', localtime), "\t$reason\t", ($raw =~ s/\s+/ /gr), "\n";
            close $w;
        }
        exit 0;
    }
    block("this command writes or deletes under a protected path (game/mods) without the project's tools.\n"
        . (@allow ? "Allowed scripts: @allow. " : '')
        . "Split reading into a separate command. Deliberate exception: add "
        . "'# guard: <reason>' (logged to $log).");
}
exit 0;
