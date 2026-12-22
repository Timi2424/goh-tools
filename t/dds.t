#!/usr/bin/perl
# dds.t - tools/dds.pl as a library and as a command, on generated images.

use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);

my $DDS = "$FindBin::Bin/../tools/dds.pl";
{
    local @ARGV = ('info');            # the way existing scripts load it
    do $DDS;
    die "dds.pl: $@" if $@;
}
ok(defined &main::read_dds && defined &main::encode_level && defined &main::write_png,
   'do tools/dds.pl defines its functions and runs no command');

my $tmp = tempdir(CLEANUP => 1);

# A 64x32 test image: horizontal colour ramp, vertical alpha ramp.
my ($W, $H) = (64, 32);
my @rows = map { my $y = $_; join '', map { pack 'C4', $_ * 4, 255 - $_ * 4, $y * 8, 255 - $y * 8 } 0 .. $W - 1 } 0 .. $H - 1;
my $img = [$W, $H, \@rows];

sub psnr {
    my ($a, $b, $alpha) = @_;
    my ($sq, $n) = (0, 0);
    for my $y (0 .. $a->[1] - 1) {
        my @p = unpack 'C*', $a->[2][$y];
        my @q = unpack 'C*', $b->[2][$y];
        for my $i (0 .. $#p) { next if !$alpha && ($i & 3) == 3; $sq += ($p[$i] - $q[$i]) ** 2; $n++ }
    }
    my $mse = $sq / $n;
    $mse ? 10 * log(255 * 255 / $mse) / log(10) : 99;
}

# PNG round trip is lossless
main::write_png("$tmp/a.png", $img);
my $back = main::read_png("$tmp/a.png");
is_deeply($back, $img, 'PNG write/read is lossless');

# TGA round trip is lossless (bottom-up storage, BGRA swizzle)
main::write_tga("$tmp/a.tga", $img);
is_deeply(main::read_tga("$tmp/a.tga"), $img, 'TGA write/read is lossless');

# DXT1 has 1-bit alpha (pixels under 50% alpha become transparent black), so it
# gets an opaque copy of the image.
my $opaque = [$W, $H, [ map { (my $r = $_) =~ s/(...)./$1\xff/gs; $r } @rows ]];
main::write_png("$tmp/opaque.png", $opaque);

# DXT5 and DXT1 through the command line, then decode
for my $fmt (qw(DXT5 DXT1)) {
    my ($src, $ref) = $fmt eq 'DXT1' ? ("$tmp/opaque.png", $opaque) : ("$tmp/a.png", $img);
    my $out = `"$^X" "$DDS" frompng "$src" "$tmp/a_$fmt.dds" $fmt 2>&1`;
    is($? >> 8, 0, "frompng $fmt exits 0") or diag $out;
    my $x = main::read_dds("$tmp/a_$fmt.dds");
    is($x->{fmt}, $fmt, "$fmt: header format");
    is("$x->{w}x$x->{h}", "${W}x$H", "$fmt: size");
    is($x->{nmips}, 7, "$fmt: full mip chain (64x32 .. 1x1)");
    is($x->{filesize}, $x->{end}, "$fmt: file size matches the header");
    is($x->{flags}, 0x000A1007, "$fmt: flags like the game's own files");
    my $dec = main::decode_level($x, 0);
    my $p = psnr($ref, $dec, 0);
    cmp_ok($p, '>', 30, "$fmt: colour PSNR > 30 dB (got " . sprintf('%.1f', $p) . ')');
    my $m = main::decode_level($x, 6);
    is("$m->[0]x$m->[1]", '1x1', "$fmt: smallest mip decodes");
}
cmp_ok(psnr($img, main::decode_level(main::read_dds("$tmp/a_DXT5.dds"), 0), 1), '>', 30, 'DXT5 keeps the alpha ramp');

# info / topng / compare commands
my $info = `"$^X" "$DDS" info "$tmp/a_DXT5.dds" 2>&1`;
like($info, qr/64x32\s+format DXT5\s+mips 7/, 'info prints size, format and mips');
like($info, qr/file size \d+, expected \d+ \(OK\)/, 'info checks the file size');
`"$^X" "$DDS" topng "$tmp/a_DXT5.dds" "$tmp/half.png" 2 --mip 0 2>&1`;
my $half = main::read_png("$tmp/half.png");
is("$half->[0]x$half->[1]", '32x16', 'topng with scale 2 halves the image');
my $cmp = `"$^X" "$DDS" compare "$tmp/a.png" "$tmp/a.png" 2>&1`;
like($cmp, qr/MAE R 0\.000 G 0\.000 B 0\.000 A 0\.000/, 'compare of identical images is zero');

# errors
open my $w, '>:raw', "$tmp/bad.dds" or die;
print $w 'not a dds';
close $w;
eval { main::read_dds("$tmp/bad.dds") };
like($@, qr/not a DDS file/, 'a clear error for a non-DDS file');
`"$^X" "$DDS" 2>&1`;
is($? >> 8, 2, 'no command -> usage, exit 2');
`"$^X" "$DDS" --help 2>&1`;
is($? >> 8, 0, '--help exits 0');

done_testing;
