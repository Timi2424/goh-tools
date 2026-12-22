#!/usr/bin/perl
# check-file.pl - check a GEM2 script/data file before it goes into the game
#
#   perl tools/check-file.pl <file> [<file>...]
#
# Braces, depth, the glued line }{"name", non-ASCII characters. Comments
# (semicolon to end of line, outside strings) are cut before checking.
#
# Exit code: 0 = clean (warnings allowed), 1 = at least one error.
#
# A thin wrapper around GOH::Script::check_text - the same function preflight.pl
# uses. Shell deploy scripts should call this file instead of keeping their own
# copy of the check; three copies drifted apart once already.

use strict;
use warnings;
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Script;
use GOH::Util qw(usage_exit);

my $USAGE = <<'U';
usage: perl tools/check-file.pl <file> [<file>...]

Checks GEM2 files (.mi .inc .set .def .ext .pattern .reg ...): balanced braces,
closing brace without an opening one, glued }{"name" lines (the parser silently
swallows the block), parentheses balance and non-ASCII text outside comments.
Exit code 1 when any file has an error.
U
usage_exit($USAGE, 0) if @ARGV && $ARGV[0] =~ /^(-h|--help)$/;
usage_exit($USAGE, 2) unless @ARGV;

my $errors = 0;
for my $f (@ARGV) {
    open(my $h, '<:raw', $f) or do { print "ERROR $f: cannot open ($!)\n"; $errors++; next };
    local $/;
    my $txt = <$h>;
    close $h;
    # Last three path parts, not just the name: the game has several
    # units_eng.set files in different folders and the name alone does not say which.
    my @parts = split m{[/\\]}, $f;
    my $n = join '/', @parts[($#parts > 2 ? $#parts - 2 : 0) .. $#parts];
    for my $p (GOH::Script::check_text($txt)) {
        printf "%s %s%s: %s\n", ($p->{level} eq 'error' ? 'ERROR' : 'warn '),
            $n, ($p->{line} ? ":$p->{line}" : ''), $p->{msg};
        $errors++ if $p->{level} eq 'error';
    }
}
exit($errors ? 1 : 0);
