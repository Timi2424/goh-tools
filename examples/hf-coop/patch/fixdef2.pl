# fixdef2.pl <file.inc> - does {impulse up ...} throw the canopy upwards (example)
use strict; use warnings;
my $f = shift or die "usage: perl fixdef2.pl <file>\n";
open(my $h,'<:raw',$f) or die $!; local $/; my $c = <$h>; close $h;
my @L = split /(?<=\n)/, $c;
my ($s,$e);
for my $i (0..$#L) {
  $s = $i if !defined($s) && $L[$i] =~ /\(define "conquest_paradrop_point"/;
  if (defined($s) && $i > $s && $L[$i] =~ /\{delay %lifetime/) { $e = $i; last }
}
die "block not found\n" unless defined $s && defined $e;
my $T = "\t";
my @new = (
  ($T x 2).";// TEST 2 - does impulse up throw the canopy upwards\n",
  ($T x 2)."{delay 2  {spawn \"paratrooper_attach\"}}\t\t\t\t\t;// A - reference, nothing added\n",
  ($T x 2)."{delay 5  {spawn \"paratrooper_attach\" {impulse up 2 1}}}\t;// B - weak, like debris\n",
  ($T x 2)."{delay 8  {spawn \"paratrooper_attach\" {impulse up 20 1}}}\t;// C - 10x stronger\n",
  ($T x 2)."{delay 11 {spawn \"paratrooper_attach\" {impulse up 100 1}}}\t;// D - very strong\n",
);
splice(@L, $s+5, $e-$s-5, @new);
open(my $w,'>:raw',$f) or die $!; print $w join('',@L); close $w;
print "replaced\n";
