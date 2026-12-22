package cmds;
# Extra harness commands, kept apart so harness.pl stays readable.
# Called from harness.pl with a context hash (buffer, strings, .text, helpers).

use strict; use warnings;

# ---- dis: partial disassembler ----
sub dis {
    my ($ctx, $rva, $n) = @_;
    $n //= 24;
    my ($fs, $fe) = $ctx->{fn_of}->($rva);
    printf "function 0x%x .. 0x%x  (%d B)\n\n", $fs, $fe, $fe-$fs if $fs;
    my $cur = $rva;
    for (1 .. $n) {
        my $off = $ctx->{rva2off}->($cur) or last;
        my ($txt, $len) = dis::one($ctx->{buf}, $off, $cur);
        $len = 1 if !$len || $len < 1;
        my $raw = join ' ', map { sprintf '%02x', ord } split //, substr($ctx->{buf}, $off, $len);
        my $note = '';
        if ($txt =~ /-> 0x([0-9a-f]+)/) {
            my $t = hex($1);
            $note = sprintf('   ; "%s"', $ctx->{str}{$t}) if exists $ctx->{str}{$t};
        }
        printf "  0x%06x  %-24s %s%s\n", $cur, $raw, $txt, $note;
        $cur += $len;
        last if $fe && $cur >= $fe;
    }
}

# ---- pattern: byte search, ?? as a wildcard ----
sub pattern {
    my ($ctx, $pat) = @_;
    die "give a pattern, e.g. 48895c2408 or 4889??2408\n" unless defined $pat;
    $pat =~ s/\s+//g;
    die "odd number of hex digits\n" if length($pat) % 2;
    my (@by, @mask);
    while ($pat =~ /(..)/g) {
        my $p = $1;
        if ($p eq '??') { push @by, 0; push @mask, 0 }
        else            { push @by, hex($p); push @mask, 1 }
    }
    my $t    = $ctx->{text};
    my $code = substr($ctx->{buf}, $t->{rp}, $t->{rsz});
    my $hits = 0;
  OUTER:
    for my $i (0 .. length($code) - scalar(@by)) {
        for my $k (0 .. $#by) {
            next OUTER if $mask[$k] && ord(substr($code, $i+$k, 1)) != $by[$k];
        }
        my $rva = $t->{va} + $i;
        my ($fs, $fe) = $ctx->{fn_of}->($rva);
        printf "  0x%06x", $rva;
        printf "   function 0x%x +0x%x", $fs, $rva - $fs if $fs;
        print "\n";
        last if ++$hits >= 40;
    }
    printf "hits: %s\n", ($hits >= 40 ? '40+ (truncated)' : $hits);
    print "\nA unique pattern = usable as a patch anchor that survives game updates.\n"
        if $hits == 1;
}

# ---- strblock: a contiguous block of strings, usually a name table ----
sub strblock {
    my ($ctx, $rva, $n) = @_;
    $n //= 60;
    my @k = sort { $a <=> $b }
            grep { $_ >= $rva - 0x200 && $_ <= $rva + 0x4000 } keys %{$ctx->{str}};
    printf "strings around 0x%x:\n", $rva;
    my ($c, $prev) = (0, undef);
    for my $a (@k) {
        my $gap = defined $prev ? $a - $prev : 0;
        print "  ---- gap " . sprintf("%d B", $gap) . " ----\n" if defined $prev && $gap > 64;
        printf "  0x%08x  %s\n", $a, $ctx->{str}{$a};
        $prev = $a + length($ctx->{str}{$a}) + 1;
        last if ++$c >= $n;
    }
    print "\nA contiguous block without big gaps is usually a name table -\n"
        . "that is what the engine's lists of actions, terms and enums look like.\n";
}

1;
