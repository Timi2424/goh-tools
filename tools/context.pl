#!/usr/bin/perl
# context.pl - where may a given name be used?
#
#   perl tools/context.pl <name> [<name>...]
#   perl tools/context.pl --refresh           rebuild the corpus from the paks, and the index
#
# WHY THIS EXISTS
# The dictionary from the binary (data/dictionary/tables.txt) says WHAT the engine
# knows. It does not say IN WHICH FILE you may use it. "TravelAltitude" from the
# airborne chassis table looked like a .ext key - written into a .ext it crashed
# the game and broke campaign loading.
#
# The "context" column of the dictionary narrows the candidates but does not
# decide; that is why some entries are marked "data?" with a question mark.
# THE ONLY RELIABLE PROOF THAT A NAME IS ALLOWED IS AN OCCURRENCE IN A REAL FILE
# OF THE SAME TYPE. That is what this script is for.
#
# The reverse direction is even stronger: if a name is neither in the binary nor
# in any game file - it does not exist.
#
# The corpus, the index and the rules for "what counts as evidence" live in
# GOH::Corpus - the same module check-keys.pl and preflight.pl use.

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Corpus;
use GOH::Util qw(usage_exit);

my $ROOT = $GOH::Corpus::ROOT;
my $DICT = "$ROOT/data/dictionary/tables.txt";
my $ENUM = "$ROOT/data/dictionary/enums.txt";

my $USAGE = <<'U';
usage: perl tools/context.pl <name> [<name>...]
       perl tools/context.pl --refresh

For each name: where it appears in the dictionary extracted from the game binary
(C++ class, context, parameters) and how real game files use it, per file type:
as a key {name ...}, a block {"name" ...} or a parameter inside a block.
--refresh rebuilds the corpus cache and the index from the game's paks.
U
usage_exit($USAGE, 0) if @ARGV && $ARGV[0] =~ /^(-h|--help)$/;
if (@ARGV && $ARGV[0] =~ /^--(refresh|odswiez)$/) { GOH::Corpus::build(); exit 0 }
my @wanted = @ARGV;
usage_exit($USAGE, 2) unless @wanted;
GOH::Corpus::build() unless GOH::Corpus::has_index();

if (my @old = GOH::Corpus::stale_paks()) {
    printf "NOTE: %d pak(s) newer than the corpus (%s...) - run --refresh\n", scalar @old, $old[0];
}
print "NOTE: no dictionary at $DICT - build it with: perl pe/dictionary.pl <exe> gen data/dictionary\n"
    unless -f $DICT;

my ($ix, $lc) = GOH::Corpus::load_index(@wanted);

# ---------- dictionary ----------
sub from_dictionary {
    my $name = shift;
    my @hit;
    for my $file ($DICT, $ENUM) {
        open my $h, '<', $file or next;
        my $mod = '?';
        while (<$h>) {
            if (/^=== 0x\w+\s+(\S+)/) { $mod = $1; next }
            if ($file eq $DICT) {
                next unless /^  (\S+)\s+(\S+)\s+(\S+)(.*)$/;
                my ($n, $cls, $ctx, $par) = ($1, $2, $3, trim($4));
                if ($n eq $name) {
                    push @hit, { module => $mod, class => $cls, context => $ctx, par => $par };
                }
                # A name is sometimes a PARAMETER of an action rather than a table
                # entry - like "local_offset" of spawn. Without this the script
                # would say "not in the binary" about something that is there.
                elsif (grep { $_ eq $name } split /\s+/, $par) {
                    push @hit, { module => $mod, class => "parameter of $n ($cls)", context => $ctx, par => '' };
                }
            } else {
                next unless /"\Q$name\E"/;
                next unless /^(0x\w+)\s+(\S+)\s+(\S+)/;
                push @hit, { module => $2, class => "enum $1", context => $3, par => '' };
            }
        }
        close $h;
    }
    @hit;
}
sub trim { my $s = shift // ''; $s =~ s/^\s+|\s+$//g; $s }

# ---------- report ----------
for my $name (@wanted) {
    print "\n", "=" x 68, "\n  $name\n", "=" x 68, "\n";

    my @d = from_dictionary($name);
    print "\n-- dictionary from the binary --\n";
    if (@d) {
        printf "  %-30s %-10s %s\n", 'C++ class', 'context', 'parameters';
        printf "  %-30s %-10s %s\n", $_->{class}, $_->{context}, $_->{par} || '-' for @d;
    } else {
        print "  NOT IN THE BINARY. If it is not below either - the name does not exist.\n";
    }

    print "\n-- occurrences in real files (no comments, not your own files) --\n";
    my $po = $ix->{$name} || {};
    unless (%$po) {
        if (@d) {
            print "  NONE. The engine knows this name, but the game never uses it -\n";
            print "  a CANDIDATE, not confirmed syntax. Try it in the lab.\n";
        } else {
            print "  NONE. Neither in the binary nor in the game files - it DOES NOT EXIST.\n";
            print "  (this is what TravelAltitude looked like before the crash)\n";
        }
        if (my $other = $lc->{lc $name}) {
            my %u = map { $_->[0] => 1 } grep { $_->[0] ne $name } @$other;
            print "  BUT in another letter case it does appear: ", join(', ', sort keys %u), "\n" if %u;
        }
        next;
    }

    my $sum = sub { my $x = shift; $x->{k} + $x->{b} + $x->{p} };
    printf "  %-10s %7s %7s %8s %9s   %s\n", 'type', 'files', '{name', '{"name', 'parameter', 'example';
    for my $e (sort { $sum->($po->{$b}) <=> $sum->($po->{$a}) } keys %$po) {
        my $x = $po->{$e};
        printf "  .%-9s %7d %7d %8d %9d   %s\n", $e, @$x{qw(files k b p ex)};
    }

    print "\n-- verdict --\n";
    for my $e (sort keys %$po) {
        my $x = $po->{$e};
        my @how;
        push @how, "key {$name ...}"            if $x->{k};
        push @how, "block {\"$name\" ...}"      if $x->{b};
        push @how, "parameter inside a block" if $x->{p};
        printf "  .%-9s %s\n", $e, join(', ', @how);
    }
}
