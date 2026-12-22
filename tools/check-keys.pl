#!/usr/bin/perl
# check-keys.pl - do the keys in a .ext / .def appear in real game files?
#
#   perl tools/check-keys.pl <file> [<file>...]
#
# The TravelAltitude class of bug: a name taken from the binary, written as a
# .ext key, crash while loading the campaign. The dictionary does not catch it -
# the tables in .rdata mix the scripting API with data-file keys. This script
# compares every {name ...} key with the index of the game corpus (GOH::Corpus).
#
# It works on ANY file, not only on what already sits in a mod - TravelAltitude
# was born in an experiment, before anything reached a package.
#
# Exit code: 1 when some key appears NOWHERE in the game. The other findings
# (another file type, another letter case) are hints - exit code 0.

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Corpus;
use GOH::Util qw(usage_exit);

my $USAGE = <<'U';
usage: perl tools/check-keys.pl <file.ext|file.def> [...]

Compares every {key ...} in .ext/.def files with the corpus index built from
the game's paks (built on first use, a few minutes; refresh with
`perl tools/context.pl --refresh`).
  MISSING  the key is nowhere in the game files - likely a crash (exit code 1)
  other    the name exists, but not as a .ext/.def key
  Aa       it is a key, but in another letter case
U
usage_exit($USAGE, 0) if @ARGV && $ARGV[0] =~ /^(-h|--help)$/;
usage_exit($USAGE, 2) unless @ARGV;

unless (GOH::Corpus::has_index()) {
    print "no corpus index yet - building it (one-off, a few minutes)\n";
    GOH::Corpus::build();
}
if (my @old = GOH::Corpus::stale_paks()) {
    printf "NOTE: %d pak(s) newer than the corpus - results may be out of date (context.pl --refresh)\n",
        scalar @old;
}

my %LABEL = (missing => 'MISSING', elsewhere => 'other  ', case => 'Aa     ');
my ($missing, $checked) = (0, 0);
for my $f (@ARGV) {
    my ($ext) = $f =~ /\.(\w+)$/;
    unless ($ext && $GOH::Corpus::FAMILY{lc $ext}) { print "skipping $f - only .ext and .def\n"; next }
    open(my $h, '<:raw', $f) or do { print "cannot open $f: $!\n"; next };
    local $/;
    my $txt = <$h>;
    close $h;
    $checked++;
    (my $n = $f) =~ s{.*[/\\]}{};
    for my $p (GOH::Corpus::check_keys($txt, $ext)) {
        printf "%s %s:%d  {%s}  %s\n", $LABEL{$p->{level}}, $n, $p->{line}, $p->{name}, $p->{msg};
        $missing++ if $p->{level} eq 'missing';
    }
}
print "files checked: $checked, keys that do not exist in the game: $missing\n";
exit($missing ? 1 : 0);
