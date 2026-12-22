#!/usr/bin/perl
# check-dictionary.pl - hold the dictionary extracted from the binary against
# what really appears in game files.
#
#   perl tools/check-dictionary.pl data/dictionary/tables.txt <folder> [<folder>...]
#
# The parser and the name-extraction rules live in GOH::Script - preflight.pl
# uses the same code, so both tools see exactly the same thing.
#
# The direction that really tells you something: USED, BUT NOT IN THE DICTIONARY.
# Such a name means the extraction has a hole and the dictionary cannot be
# trusted. The reverse direction (in the dictionary, unused) is not an error -
# the engine knows more than the campaign calls.

use strict;
use warnings;
use File::Find;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Script;
use GOH::Util qw(usage_exit);

my $USAGE = <<'U';
usage: perl tools/check-dictionary.pl <tables.txt> <folder> [<folder>...]

Parses every .mi/.inc/.set under the folders and lists trigger actions, condition
terms and entity-script actions that are NOT in the matching registry of the
dictionary. Prints "RESULT: ..." last; exit code 1 when any name is missing.
U
usage_exit($USAGE, 0) if @ARGV && $ARGV[0] =~ /^(-h|--help)$/;
my ($dict, @dirs) = @ARGV;
usage_exit($USAGE, 2) unless $dict && @dirs;

# ---------- dictionary ----------
# Each section is checked against its own registry. A flat set of every name in
# tables.txt let the non-existent term "1.time" through, because the same dump
# holds Lua tables with os.time - see GOH::Script::%REGISTRIES.
my $entries = GOH::Script::load_dictionary($dict);
die "$dict: $!\n" unless $entries;
my $gem2 = GOH::Script::all_names($entries);
my %reg = map { $_ => GOH::Script::names_for($entries, $_) } keys %GOH::Script::REGISTRIES;
printf "dictionary: %d names (%s), %d of them in GEM2 registries\n",
    scalar keys %$entries, $dict, scalar keys %$gem2;

# ---------- corpus ----------
my @files;
for my $dir (@dirs) { find(sub { push @files, $File::Find::name if -f }, $dir) }

my (%act_mi, %term_mi, %act_ent);
my %bucket = (mi_action => \%act_mi, mi_term => \%term_mi, entity_action => \%act_ent);
my ($n_mi, $n_ent, $bytes) = (0, 0, 0);
for my $f (@files) {
    next unless $f =~ /\.(mi|inc|set)$/i;
    open my $h, '<:raw', $f or next;
    my $txt = do { local $/; <$h> };
    close $h;
    next unless $txt =~ /\{/;
    $bytes += length $txt;

    my $u = GOH::Script::usages($txt);
    $bucket{ $_->{kind} }{ $_->{name} }{$f} = 1 for @{ $u->{uses} };
    $n_mi++  if $u->{mi};
    $n_ent++ if $u->{ent};
}
printf "corpus    : %.1f MB, %d mission files, %d entity-script files\n\n",
    $bytes / 1048576, $n_mi, $n_ent;

# ---------- report ----------
my $gaps = 0;
sub report {
    my ($title, $kind, $used) = @_;
    my @miss = sort grep { !$reg{$kind}{$_} } keys %$used;
    printf "## %s - used: %d, not in the dictionary: %d\n", $title, scalar keys %$used, scalar @miss;
    for my $n (@miss) {
        my @f = sort keys %{ $used->{$n} };
        printf "   %-26s %3d file(s)  e.g. %s\n", $n, scalar @f, short($f[0]);
    }
    print "\n";
    $gaps += @miss;
    return @miss;
}
sub short { my $p = shift; $p =~ s{.*[/\\]([^/\\]+[/\\][^/\\]+)$}{$1}; $p }

report('TRIGGER ACTIONS (.mi)',                  'mi_action',     \%act_mi);
report('CONDITION TERMS (.mi)',                  'mi_term',       \%term_mi);
report('ENTITY SCRIPT ACTIONS (.inc/.set)',      'entity_action', \%act_ent);

my %used = (%act_mi, %term_mi, %act_ent);
my @confirmed = sort grep { $used{$_} } keys %$gem2;
printf "## confirmed in game files: %d of %d names in GEM2 registries\n\n",
    scalar @confirmed, scalar keys %$gem2;

printf "RESULT: %s\n", $gaps ? "$gaps names used outside the dictionary - the extraction has a hole"
                             : 'the dictionary covers every name used in the corpus';
exit($gaps ? 1 : 0);
