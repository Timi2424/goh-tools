#!/usr/bin/perl
# mkpak.pl - build a .pak from a folder.
#
#   perl tools/mkpak.pl <folder> <output.pak>
#
# A pak is a plain ZIP; we write it uncompressed (method "stored"), the way
# the game keeps its own paks, so no libraries are needed.
#
# Paths inside the archive are relative to <folder>, with forward slashes.
# Files go in byte for byte - no line-ending translation (the engine needs the
# CRLF of the original files).

use strict;
use warnings;

my $USAGE = <<'U';
usage: perl tools/mkpak.pl <folder> <output.pak>

Packs every file under <folder> into an uncompressed ZIP (.pak), paths relative
to <folder>. Files are stored byte for byte.
U
if (@ARGV && $ARGV[0] =~ /^(-h|--help)$/) { print $USAGE; exit 0 }
my ($dir, $out) = @ARGV;
unless ($dir && $out) { print STDERR $USAGE; exit 2 }
die "no such folder: $dir\n" unless -d $dir;

# ---- CRC32 ----
my @CRC;
for my $n (0 .. 255) {
    my $c = $n;
    $c = ($c & 1) ? (0xedb88320 ^ ($c >> 1)) : ($c >> 1) for 1 .. 8;
    $CRC[$n] = $c;
}
sub crc32 {
    my $c = 0xffffffff;
    $c = $CRC[($c ^ $_) & 0xff] ^ ($c >> 8) for unpack 'C*', $_[0];
    return $c ^ 0xffffffff;
}

# ---- collect files ----
my @files;
sub walk {
    my $d = shift;
    opendir(my $h, $d) or die "cannot open $d: $!\n";
    for my $e (sort grep { !/^\.\.?$/ } readdir $h) {
        my $p = "$d/$e";
        -d $p ? walk($p) : push @files, $p;
    }
    closedir $h;
}
walk($dir);
die "the folder is empty: $dir\n" unless @files;

# ---- DOS date/time ----
my @t = localtime;
my $dtime = ($t[2] << 11) | ($t[1] << 5) | int($t[0] / 2);
my $ddate = (($t[5] + 1900 - 1980) << 9) | (($t[4] + 1) << 5) | $t[3];

open(my $zip, '>:raw', $out) or die "cannot write $out: $!\n";
my @central;
my $offset = 0;

for my $f (@files) {
    open(my $in, '<:raw', $f) or die "cannot read $f: $!\n";
    my $data = do { local $/; <$in> };
    close $in;
    $data //= '';

    (my $name = $f) =~ s/^\Q$dir\E\/?//;
    $name =~ s/\\/\//g;

    my $crc = crc32($data);
    my $len = length $data;

    my $local = pack('V v v v v v V V V v v',
        0x04034b50, 20, 0, 0, $dtime, $ddate, $crc, $len, $len,
        length($name), 0);
    print $zip $local, $name, $data;

    push @central, pack('V v v v v v v V V V v v v v v V V',
        0x02014b50, 20, 20, 0, 0, $dtime, $ddate, $crc, $len, $len,
        length($name), 0, 0, 0, 0, 0, $offset) . $name;

    $offset += length($local) + length($name) + $len;
    printf "  %-52s %8d B\n", $name, $len;
}

my $cd = join '', @central;
print $zip $cd;
print $zip pack('V v v v v V V v',
    0x06054b50, 0, 0, scalar(@central), scalar(@central),
    length($cd), $offset, 0);
close $zip;

printf "\n%s: %d files, %d B\n", $out, scalar(@files), -s $out;
