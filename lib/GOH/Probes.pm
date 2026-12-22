package GOH::Probes;
# GOH::Probes - log patterns that prove your code REACHED the engine.
#
# Shared by report.pl and lab.pl. Blocks to paste into game files: snippets/probes.inc.
#
# The rest of the log says what broke; probes say what ran. Silence in the log
# does not tell success from failure - a successful spawn, emit or owner change
# logs nothing at all.

use strict;
use warnings;

our $VERSION = '0.1.0';

# [ name, pattern, what it means, lines of context after the hit ]
# A parse error gets 20: the load path, the file and the line number with the
# << token come in the lines AFTER the message.
our @PATTERNS = (
    ['file is alive (parse error)' => qr/unexpected token/,       'loading reached the file',          20],
    ['waypoint probe'              => qr/Waypoint \S+ not found/, 'a trigger action ran',              0],
    ['bone probe'                  => qr/Bone \S+ not found/,     'the entity script reached a spawn', 0],
    ['unknown script command'      => qr/unknown script command/, 'an action name does not exist',     0],
    ['unknown squad'               => qr/Squad "\S+" not found/,  'a squad action ran',                0],
    # goh_probe is the marker used in snippets/probes.inc; hf_sonda is the name
    # used before 0.1.0.
    ['probe marker'                => qr/goh_probe|hf_sonda/i,    'anything named goh_probe',          0],
    # Found in the lab: {player "255"} in a selector. Gives file and line, and
    # the mission keeps running - so the value is silently dropped.
    ['value outside the enum'      => qr/value "[^"]*" is invalid for enum/, 'a parameter got a value that is not allowed - ignored', 0],
    # Found in the lab: {count {op ">>"}} - an operator borrowed from a mod, the
    # game does not know it. The assertion gives file and line, and the
    # condition silently does nothing.
    ['enum assertion (file:line)'  => qr/Assertion failed : tvalue != EnumInvalidId/, 'unknown enum value - this fragment DOES NOT WORK', 0],
    # Found in the lab: a flight waypoint at altitude 0 - both planes flew to
    # one point and crashed.
    ['move to zero'                => qr/Moving to zero bug/,     'a move order with a bad target - check the waypoint position', 0],
);

# Returns the hits: { name, means, count, context => [lines] }
sub scan {
    my ($lines) = @_;
    my @out;
    for my $s (@PATTERNS) {
        my ($name, $re, $means, $ctx) = @$s;
        my @idx = grep { $lines->[$_] =~ $re } 0 .. $#$lines;
        next unless @idx;
        my $i = $idx[0];
        my $to = $i + $ctx;
        $to = $#$lines if $to > $#$lines;
        push @out, { name => $name, means => $means, count => scalar @idx,
                     context => [ map { s/\s+$//r } @{$lines}[$i .. $to] ] };
    }
    @out;
}

1;
