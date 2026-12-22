#!/usr/bin/perl
# dds.pl - DDS <-> PNG/TGA in pure Perl (no Imager, GD or Python).
#
#   perl tools/dds.pl info    file.dds [...]
#   perl tools/dds.pl topng   in.(dds|png|tga) out.(png|tga) [scale] [--mip N] [--rect x,y,w,h] [--grid N]
#   perl tools/dds.pl frompng in.(png|tga) out.dds [DXT5|DXT1]
#   perl tools/dds.pl compare a.(dds|png) b.(dds|png) [--mip N]
#
# Reads:  DXT1/BC1, DXT3/BC2, DXT5/BC3, uncompressed RGB/RGBA (16/24/32-bit masks),
#         the DX10 header (BC1-3, R8G8B8A8, B8G8R8A8/X8).
# Writes: DXT5 / DXT1 with a full mip chain; the header looks like the game's own
#         files (flags 0x000A1007, caps 0x00401008, pitchOrLinearSize = size of mip 0, depth 0).
# topng:  scale = integer shrink factor (box filter); --rect cuts a rectangle in the
#         coordinates AFTER picking the mip, BEFORE scaling.
# TGA:    reads type 2/10 (24/32 bit), writes type 2, 32 bit, bottom-up - like the
#         icons in interface/scene.pak.
# PNG:    8-bit input, no interlace, colour types 0/2/4/6, every row filter.
# PNG compression uses Compress::Zlib; without it the writer falls back to
# "stored" blocks (own adler32/crc32).
#
# Also a library: `do 'tools/dds.pl'` (or require) defines read_dds, decode_level,
# encode_level, write_dds, read_png, write_png, read_tga, write_tga, load_any,
# crop, downscale, halve ... in the caller's package and runs no command.

use strict;
use warnings;
use Time::HiRes qw(time);

my $HAVE_ZLIB = eval { require Compress::Zlib; 1 } ? 1 : 0;

# ------------------------------------------------------------------ tables
my (@E5, @E6);
$E5[$_] = ($_ << 3) | ($_ >> 2) for 0 .. 31;
$E6[$_] = ($_ << 2) | ($_ >> 4) for 0 .. 63;
my @T4;     # colour index byte -> four 2-bit indices
for my $b (0 .. 255) { $T4[$b] = [ $b & 3, ($b >> 2) & 3, ($b >> 4) & 3, ($b >> 6) & 3 ] }
my @T12;    # 12 bits of DXT5 alpha indices -> four 3-bit indices
for my $v (0 .. 4095) { $T12[$v] = [ $v & 7, ($v >> 3) & 7, ($v >> 6) & 7, ($v >> 9) & 7 ] }
my @AIDX = (1, 7, 6, 5, 4, 3, 2, 0);   # level k/7 (from amin) -> DXT5 index (8-level mode)
my @CIDX4 = (0, 2, 3, 1);              # t*3 -> colour index (4-colour mode)
my @CIDX3 = (0, 2, 1);                 # t*2 -> colour index (3-colour DXT1 mode)

my %DXGI = (70 => 'DXT1', 71 => 'DXT1', 72 => 'DXT1', 73 => 'DXT3', 74 => 'DXT3', 75 => 'DXT3',
            76 => 'DXT5', 77 => 'DXT5', 78 => 'DXT5', 27 => 'RGBA8', 28 => 'RGBA8', 29 => 'RGBA8',
            87 => 'BGRA8', 90 => 'BGRA8', 91 => 'BGRA8', 88 => 'BGRX8', 92 => 'BGRX8', 93 => 'BGRX8');

# ------------------------------------------------------------------ DDS: reading
sub slurp {
    my ($f) = @_;
    open my $fh, '<:raw', $f or die "cannot open $f: $!\n";
    local $/;
    my $d = <$fh>;
    close $fh;
    return $d;
}

sub read_dds {
    my ($file) = @_;
    my $d = slurp($file);
    die "$file: not a DDS file\n" unless substr($d, 0, 4) eq 'DDS ';
    my @h = unpack 'V31', substr($d, 4, 124);
    my %x = (file => $file, data => \$d);
    @x{qw(size flags h w pitch depth mips)} = @h[0 .. 6];
    my @pf = @h[18 .. 25];
    @x{qw(pf_size pf_flags fourcc bits rmask gmask bmask amask)} = @pf;
    @x{qw(caps caps2)} = @h[26, 27];
    $x{fourcc_s} = pack 'V', $x{fourcc};
    my $off = 128;
    my $fmt;
    if ($x{pf_flags} & 4) {
        my $cc = $x{fourcc_s};
        if ($cc eq 'DX10') {
            my ($dxgi, $dim, $misc, $asz, $misc2) = unpack 'V5', substr($d, 128, 20);
            $off += 20;
            $x{dxgi} = $dxgi;
            $fmt = $DXGI{$dxgi} or die "$file: unsupported DXGI format $dxgi\n";
            $x{arraysize} = $asz;
        } elsif ($cc eq 'DXT1' || $cc eq 'DXT3' || $cc eq 'DXT5') {
            $fmt = $cc;
        } elsif ($cc eq 'DXT2') { $fmt = 'DXT3' }
        elsif ($cc eq 'DXT4') { $fmt = 'DXT5' }
        else { die "$file: unsupported FourCC '$cc'\n" }
    } elsif ($x{pf_flags} & 0x40) {
        $fmt = 'RAW';
        $x{amask} = 0 unless $x{pf_flags} & 1;
    } else {
        die sprintf "%s: unsupported pixel format (flags 0x%x)\n", $file, $x{pf_flags};
    }
    $x{fmt} = $fmt;
    my $nm = ($x{flags} & 0x20000) && $x{mips} ? $x{mips} : 1;
    $x{nmips} = $nm;
    my ($w, $h) = @x{qw(w h)};
    my @lv;
    for my $i (0 .. $nm - 1) {
        my $sz = level_size($fmt, $w, $h, \%x);
        push @lv, { w => $w, h => $h, off => $off, size => $sz };
        $off += $sz;
        $w = $w > 1 ? $w >> 1 : 1;
        $h = $h > 1 ? $h >> 1 : 1;
    }
    $x{levels} = \@lv;
    $x{end} = $off;
    $x{filesize} = length $d;
    return \%x;
}

sub level_size {
    my ($fmt, $w, $h, $x) = @_;
    my $bw = int(($w + 3) / 4) || 1;
    my $bh = int(($h + 3) / 4) || 1;
    return $bw * $bh * 8 if $fmt eq 'DXT1';
    return $bw * $bh * 16 if $fmt eq 'DXT3' || $fmt eq 'DXT5';
    return $w * $h * 4 if $fmt =~ /^(RGBA8|BGRA8|BGRX8)$/;
    return $w * $h * int($x->{bits} / 8);
}

# returns [w, h, \@rows_RGBA]
sub decode_level {
    my ($x, $li) = @_;
    my $lv = $x->{levels}[$li] or die "no mip $li (the file has $x->{nmips})\n";
    die "truncated file: mip $li\n" if $lv->{off} + $lv->{size} > $x->{filesize};
    my $data = substr(${ $x->{data} }, $lv->{off}, $lv->{size});
    my ($w, $h, $fmt) = ($lv->{w}, $lv->{h}, $x->{fmt});
    return [$w, $h, decode_dxt(\$data, $w, $h, $fmt)] if $fmt =~ /^DXT/;
    return [$w, $h, decode_raw(\$data, $w, $h, $x)];
}

sub decode_dxt {
    my ($dr, $w, $h, $fmt) = @_;
    my $bw = int(($w + 3) / 4);
    my $bh = int(($h + 3) / 4);
    my $bs = $fmt eq 'DXT1' ? 8 : 16;
    my @AC = map { chr } 0 .. 255;
    my (%cache, %pcache);
    my $ncache = 0;
    my $pos = 0;
    my @rows;
    my $rowbytes = $w * 4;
    for my $by (0 .. $bh - 1) {
        my ($r0, $r1, $r2, $r3) = ('', '', '', '');
        for my $bx (0 .. $bw - 1) {
            my $blk = substr($$dr, $pos, $bs);
            $pos += $bs;
            my $out = $cache{$blk};
            unless (defined $out) {
                my ($c0, $c1, $ci, @ap, $ar);
                if ($bs == 8) {
                    ($c0, $c1, $ci) = unpack 'vvV', $blk;
                } else {
                    ($c0, $c1, $ci) = unpack 'vvV', substr($blk, 8, 8);
                }
                my $four = ($bs == 16 || $c0 > $c1) ? 1 : 0;
                my $pk = ($c0 << 16 | $c1) * 2 + $four;
                my $cp = $pcache{$pk};
                unless ($cp) {
                    my @a = ($E5[$c0 >> 11], $E6[($c0 >> 5) & 63], $E5[$c0 & 31]);
                    my @b = ($E5[$c1 >> 11], $E6[($c1 >> 5) & 63], $E5[$c1 & 31]);
                    my (@c2, @c3);
                    if ($four) {
                        @c2 = map { int((2 * $a[$_] + $b[$_] + 1) / 3) } 0 .. 2;
                        @c3 = map { int(($a[$_] + 2 * $b[$_] + 1) / 3) } 0 .. 2;
                    } else {
                        @c2 = map { ($a[$_] + $b[$_] + 1) >> 1 } 0 .. 2;
                        @c3 = (0, 0, 0);
                    }
                    if ($bs == 8) {
                        $cp = [pack('C4', @a, 255), pack('C4', @b, 255), pack('C4', @c2, 255),
                               pack('C4', @c3, $four ? 255 : 0)];
                    } else {
                        $cp = [pack('C3', @a), pack('C3', @b), pack('C3', @c2), pack('C3', @c3)];
                    }
                    $pcache{$pk} = $cp;
                }
                if ($bs == 8) {
                    my @s;
                    for my $j (0 .. 3) {
                        my $t = $T4[($ci >> (8 * $j)) & 255];
                        push @s, $cp->[$t->[0]] . $cp->[$t->[1]] . $cp->[$t->[2]] . $cp->[$t->[3]];
                    }
                    $out = join '', @s;
                } else {
                    my @al;
                    if ($fmt eq 'DXT5') {
                        my ($a0, $a1, @ab) = unpack 'C8', $blk;
                        my @pal = ($a0, $a1);
                        if ($a0 > $a1) {
                            push @pal, int(((8 - $_) * $a0 + ($_ - 1) * $a1 + 3) / 7) for 2 .. 7;
                        } else {
                            push @pal, int(((6 - $_) * $a0 + ($_ - 1) * $a1 + 2) / 5) for 2 .. 5;
                            push @pal, 0, 255;
                        }
                        my @pc = map { $AC[$_] } @pal;
                        my $lo = $ab[0] | $ab[1] << 8 | $ab[2] << 16;
                        my $hi = $ab[3] | $ab[4] << 8 | $ab[5] << 16;
                        for my $v ($lo & 4095, $lo >> 12, $hi & 4095, $hi >> 12) {
                            my $t = $T12[$v];
                            push @al, [ @pc[@$t] ];
                        }
                    } else {    # DXT3
                        my @nb = unpack 'C8', $blk;
                        for my $j (0 .. 3) {
                            my ($x0, $x1) = @nb[2 * $j, 2 * $j + 1];
                            push @al, [ map { $AC[$_ * 17] } $x0 & 15, $x0 >> 4, $x1 & 15, $x1 >> 4 ];
                        }
                    }
                    my @s;
                    for my $j (0 .. 3) {
                        my $t = $T4[($ci >> (8 * $j)) & 255];
                        my $a = $al[$j];
                        push @s, $cp->[$t->[0]] . $a->[0] . $cp->[$t->[1]] . $a->[1]
                               . $cp->[$t->[2]] . $a->[2] . $cp->[$t->[3]] . $a->[3];
                    }
                    $out = join '', @s;
                }
                if (++$ncache > 400000) { %cache = (); $ncache = 0 }
                $cache{$blk} = $out;
            }
            $r0 .= substr($out, 0, 16);
            $r1 .= substr($out, 16, 16);
            $r2 .= substr($out, 32, 16);
            $r3 .= substr($out, 48, 16);
        }
        for my $r ($r0, $r1, $r2, $r3) {
            last if @rows >= $h;
            push @rows, length($r) > $rowbytes ? substr($r, 0, $rowbytes) : $r;
        }
    }
    return \@rows;
}

sub mask_info {
    my ($m) = @_;
    return (0, 0) unless $m;
    my $sh = 0;
    $sh++ until ($m >> $sh) & 1;
    my $n = 0;
    $n++ while ($m >> ($sh + $n)) & 1;
    return ($sh, $n);
}

sub decode_raw {
    my ($dr, $w, $h, $x) = @_;
    my $fmt = $x->{fmt};
    my @rows;
    if ($fmt eq 'RGBA8') {
        push @rows, substr($$dr, $_ * $w * 4, $w * 4) for 0 .. $h - 1;
        return \@rows;
    }
    if ($fmt eq 'BGRA8' || $fmt eq 'BGRX8') {
        for my $y (0 .. $h - 1) {
            my $r = substr($$dr, $y * $w * 4, $w * 4);
            $r =~ s/(.)(.)(.)(.)/$3$2$1$4/gs;
            $r =~ s/(...)./$1\xff/gs if $fmt eq 'BGRX8';
            push @rows, $r;
        }
        return \@rows;
    }
    my $bpp = int($x->{bits} / 8);
    my @m = map { [ mask_info($_) ] } @{$x}{qw(rmask gmask bmask amask)};
    my $std32 = $bpp == 4 && $x->{rmask} == 0xff0000 && $x->{gmask} == 0xff00 && $x->{bmask} == 0xff;
    my $std24 = $bpp == 3 && $x->{rmask} == 0xff0000 && $x->{gmask} == 0xff00 && $x->{bmask} == 0xff;
    for my $y (0 .. $h - 1) {
        my $r = substr($$dr, $y * $w * $bpp, $w * $bpp);
        if ($std32) {
            $r =~ s/(.)(.)(.)(.)/$3$2$1$4/gs;
            $r =~ s/(...)./$1\xff/gs unless $x->{amask} == 0xff000000;
        } elsif ($std24) {
            $r =~ s/(.)(.)(.)/$3$2$1\xff/gs;
        } else {
            my @v = $bpp == 4 ? unpack('V*', $r) : $bpp == 2 ? unpack('v*', $r)
                  : map { unpack('V', $_ . "\0") } unpack('(a3)*', $r);
            my $o = '';
            for my $p (@v) {
                my @c;
                for my $k (0 .. 3) {
                    my ($sh, $n) = @{ $m[$k] };
                    if (!$n) { push @c, $k == 3 ? 255 : 0; next }
                    my $val = ($p >> $sh) & ((1 << $n) - 1);
                    push @c, int($val * 255 / ((1 << $n) - 1) + 0.5);
                }
                $o .= pack 'C4', @c;
            }
            $r = $o;
        }
        push @rows, $r;
    }
    return \@rows;
}

# ------------------------------------------------------------------ image operations
sub crop {
    my ($img, $x0, $y0, $cw, $ch) = @_;
    my ($w, $h, $rows) = @$img;
    $x0 = 0 if $x0 < 0;
    $y0 = 0 if $y0 < 0;
    $cw = $w - $x0 if $x0 + $cw > $w;
    $ch = $h - $y0 if $y0 + $ch > $h;
    die "empty rectangle\n" if $cw <= 0 || $ch <= 0;
    my @r = map { substr($rows->[$_], $x0 * 4, $cw * 4) } $y0 .. $y0 + $ch - 1;
    return [$cw, $ch, \@r];
}

sub downscale {    # box filter, integer factor
    my ($img, $s) = @_;
    return $img if $s <= 1;
    my ($w, $h, $rows) = @$img;
    my $ow = int($w / $s) || 1;
    my $oh = int($h / $s) || 1;
    my $n = $s * $s;
    my $half = int($n / 2);
    my $skip = 4 * ($s - 1);
    my @out;
    for my $oy (0 .. $oh - 1) {
        my @acc = (0) x ($ow * 4);
        for my $j (0 .. $s - 1) {
            my $y = $oy * $s + $j;
            $y = $h - 1 if $y >= $h;
            my $row = $rows->[$y];
            for my $k (0 .. $s - 1) {
                my $x = $k;
                $x = $w - 1 if $x >= $w;
                my @v = unpack('x' . ($x * 4) . "(C4 x$skip)$ow", $row . ("\0" x (4 * $s)));
                $acc[$_] += $v[$_] for 0 .. $#acc;
            }
        }
        push @out, pack 'C*', map { int(($_ + $half) / $n) } @acc;
    }
    return [$ow, $oh, \@out];
}

sub grid {         # a line every N source pixels: magenta, every 4N yellow (for reading coordinates)
    my ($img, $n, $x0, $y0, $s) = @_;
    my ($w, $h, $rows) = @$img;
    my $hit = sub { my ($src) = @_; my $k = int(($src + $s - 1) / $n) * $n;
                    return 0 if $k > $src + $s - 1 || $k < $src; return $k % (4 * $n) == 0 ? 2 : 1 };
    my @col = ('', "\xff\x00\xff\xff", "\xff\xff\x00\xff");
    my @cx = map { $hit->($x0 + $_ * $s) } 0 .. $w - 1;
    for my $oy (0 .. $h - 1) {
        my $hy = $hit->($y0 + $oy * $s);
        if ($hy) { $rows->[$oy] = $col[$hy] x $w; next }
        for my $ox (grep { $cx[$_] } 0 .. $w - 1) { substr($rows->[$oy], $ox * 4, 4) = $col[$cx[$ox]] }
    }
}

sub halve {        # 2x2 average for the mip chain
    my ($img) = @_;
    my ($w, $h, $rows) = @$img;
    my $nw = $w > 1 ? $w >> 1 : 1;
    my $nh = $h > 1 ? $h >> 1 : 1;
    my @out;
    for my $oy (0 .. $nh - 1) {
        my $ya = 2 * $oy;
        my $yb = $ya + 1 < $h ? $ya + 1 : $h - 1;
        my @a = unpack 'C*', $rows->[$ya];
        my @b = unpack 'C*', $rows->[$yb];
        my @s = map { $a[$_] + $b[$_] } 0 .. $#a;
        my @o;
        if ($w == 1) {
            @o = map { ($_ + 1) >> 1 } @s;
        } else {
            for my $ox (0 .. $nw - 1) {
                my $i = 8 * $ox;
                push @o, ($s[$i] + $s[$i + 4] + 2) >> 2, ($s[$i + 1] + $s[$i + 5] + 2) >> 2,
                         ($s[$i + 2] + $s[$i + 6] + 2) >> 2, ($s[$i + 3] + $s[$i + 7] + 2) >> 2;
            }
        }
        push @out, pack 'C*', @o;
    }
    return [$nw, $nh, \@out];
}

# ------------------------------------------------------------------ block encoder
sub enc_color {    # @$p = 64 RGBA bytes; returns the 8 bytes of the colour block
    my ($p, $dxt1) = @_;
    my @use;
    my $transp = 0;
    if ($dxt1) {
        for my $i (0 .. 15) { if ($p->[$i * 4 + 3] < 128) { $transp = 1 } else { push @use, $i } }
        return pack('vvV', 0, 0, 0xFFFFFFFF) unless @use;
    } else {
        @use = (0 .. 15);
    }
    my $n = @use;
    my ($sr, $sg, $sb) = (0, 0, 0);
    for my $i (@use) { my $o = $i * 4; $sr += $p->[$o]; $sg += $p->[$o + 1]; $sb += $p->[$o + 2] }
    my ($mr, $mg, $mb) = ($sr / $n, $sg / $n, $sb / $n);
    my ($rr, $rg, $rb, $gg, $gb, $bb) = (0) x 6;
    for my $i (@use) {
        my $o = $i * 4;
        my $dr = $p->[$o] - $mr;
        my $dg = $p->[$o + 1] - $mg;
        my $db = $p->[$o + 2] - $mb;
        $rr += $dr * $dr; $rg += $dr * $dg; $rb += $dr * $db;
        $gg += $dg * $dg; $gb += $dg * $db; $bb += $db * $db;
    }
    my @e0;
    my @e1;
    if ($rr + $gg + $bb < 1e-6) {
        @e0 = @e1 = ($mr, $mg, $mb);
    } else {
        my ($vr, $vg, $vb) = $rr >= $gg && $rr >= $bb ? ($rr, $rg, $rb)
                           : $gg >= $bb ? ($rg, $gg, $gb) : ($rb, $gb, $bb);
        for (1 .. 6) {
            my $nr = $rr * $vr + $rg * $vg + $rb * $vb;
            my $ng = $rg * $vr + $gg * $vg + $gb * $vb;
            my $nb = $rb * $vr + $gb * $vg + $bb * $vb;
            my $m = abs($nr);
            $m = abs($ng) if abs($ng) > $m;
            $m = abs($nb) if abs($nb) > $m;
            last if $m == 0;
            ($vr, $vg, $vb) = ($nr / $m, $ng / $m, $nb / $m);
        }
        my $vv = $vr * $vr + $vg * $vg + $vb * $vb;
        my ($tmin, $tmax) = (1e30, -1e30);
        for my $i (@use) {
            my $o = $i * 4;
            my $t = ($p->[$o] - $mr) * $vr + ($p->[$o + 1] - $mg) * $vg + ($p->[$o + 2] - $mb) * $vb;
            $tmin = $t if $t < $tmin;
            $tmax = $t if $t > $tmax;
        }
        $tmin /= $vv;
        $tmax /= $vv;
        @e0 = ($mr + $tmin * $vr, $mg + $tmin * $vg, $mb + $tmin * $vb);
        @e1 = ($mr + $tmax * $vr, $mg + $tmax * $vg, $mb + $tmax * $vb);
    }
    my $q0 = q565(@e0);
    my $q1 = q565(@e1);
    my $four = !$transp;
    if ($four) { ($q0, $q1) = ($q1, $q0) if $q0 < $q1 }    # c0 > c1: 4 colours
    else       { ($q0, $q1) = ($q1, $q0) if $q0 > $q1 }    # c0 <= c1: 3 colours + transparent
    my $bits = 0;
    if ($q0 == $q1) {
        if ($transp) {
            for my $i (0 .. 15) { $bits |= 3 << (2 * $i) if $p->[$i * 4 + 3] < 128 }
        }
        return pack 'vvV', $q0, $q1, $bits;
    }
    my @a = ($E5[$q0 >> 11], $E6[($q0 >> 5) & 63], $E5[$q0 & 31]);
    my @b = ($E5[$q1 >> 11], $E6[($q1 >> 5) & 63], $E5[$q1 & 31]);
    my ($dr, $dg, $db) = ($b[0] - $a[0], $b[1] - $a[1], $b[2] - $a[2]);
    my $den = $dr * $dr + $dg * $dg + $db * $db;
    my $steps = $four ? 3 : 2;
    my $map = $four ? \@CIDX4 : \@CIDX3;
    my $f = $steps / $den;
    for my $i (0 .. 15) {
        my $o = $i * 4;
        my $ix;
        if ($transp && $p->[$o + 3] < 128) {
            $ix = 3;
        } else {
            my $k = int((($p->[$o] - $a[0]) * $dr + ($p->[$o + 1] - $a[1]) * $dg
                       + ($p->[$o + 2] - $a[2]) * $db) * $f + 0.5);
            $k = 0 if $k < 0;
            $k = $steps if $k > $steps;
            $ix = $map->[$k];
        }
        $bits |= $ix << (2 * $i);
    }
    return pack 'vvV', $q0, $q1, $bits;
}

sub q565 {
    my ($r, $g, $b) = @_;
    for ($r, $g, $b) { $_ = 0 if $_ < 0; $_ = 255 if $_ > 255 }
    return (int($r * 31 / 255 + 0.5) << 11) | (int($g * 63 / 255 + 0.5) << 5) | int($b * 31 / 255 + 0.5);
}

sub enc_alpha5 {
    my ($p) = @_;
    my ($amin, $amax) = (255, 0);
    for (my $i = 3; $i < 64; $i += 4) {
        my $a = $p->[$i];
        $amin = $a if $a < $amin;
        $amax = $a if $a > $amax;
    }
    return pack('CC', $amax, $amax) . ("\0" x 6) if $amin == $amax;
    my $f = 7 / ($amax - $amin);
    my ($lo, $hi) = (0, 0);
    for my $i (0 .. 7)  { $lo |= $AIDX[int(($p->[$i * 4 + 3] - $amin) * $f + 0.5)] << (3 * $i) }
    for my $i (8 .. 15) { $hi |= $AIDX[int(($p->[$i * 4 + 3] - $amin) * $f + 0.5)] << (3 * ($i - 8)) }
    return pack('CC', $amax, $amin) . substr(pack('V', $lo), 0, 3) . substr(pack('V', $hi), 0, 3);
}

sub encode_level {
    my ($img, $fmt) = @_;
    my ($w, $h, $rows) = @$img;
    my $dxt1 = $fmt eq 'DXT1';
    my $out = '';
    my %cache;
    my $nc = 0;
    for (my $by = 0; $by < $h; $by += 4) {
        my @yy = map { my $y = $by + $_; $y < $h ? $y : $h - 1 } 0 .. 3;
        for (my $bx = 0; $bx < $w; $bx += 4) {
            my $s;
            if ($bx + 4 <= $w) {
                $s = join '', map { substr($rows->[$_], $bx * 4, 16) } @yy;
            } else {
                $s = '';
                for my $y (@yy) {
                    for my $k (0 .. 3) {
                        my $x = $bx + $k;
                        $x = $w - 1 if $x >= $w;
                        $s .= substr($rows->[$y], $x * 4, 4);
                    }
                }
            }
            my $e = $cache{$s};
            unless (defined $e) {
                my @p = unpack 'C64', $s;
                if ($s eq substr($s, 0, 4) x 16 && !($dxt1 && $p[3] < 128)) {
                    my $q = q565(@p[0 .. 2]);
                    $e = pack 'vvV', $q, $q, 0;
                    $e = pack('CC', $p[3], $p[3]) . ("\0" x 6) . $e unless $dxt1;
                } else {
                    $e = $dxt1 ? enc_color(\@p, 1) : enc_alpha5(\@p) . enc_color(\@p, 0);
                }
                if (++$nc > 300000) { %cache = (); $nc = 0 }
                $cache{$s} = $e;
            }
            $out .= $e;
        }
    }
    return $out;
}

sub write_dds {
    my ($file, $fmt, $levels, $datas) = @_;
    my ($w, $h) = @{ $levels->[0] }[0, 1];
    my $nm = @$levels;
    my $flags = 0x1007 | 0x80000 | ($nm > 1 ? 0x20000 : 0);
    my $caps = 0x1000 | ($nm > 1 ? 0x400008 : 0);
    my @h = (124, $flags, $h, $w, length($datas->[0]), 0, $nm, (0) x 11,
             32, 4, unpack('V', $fmt), 0, 0, 0, 0, 0, $caps, 0, 0, 0, 0);
    open my $fh, '>:raw', $file or die "cannot write $file: $!\n";
    print $fh 'DDS ', pack('V31', @h), @$datas;
    close $fh;
}

# ------------------------------------------------------------------ PNG
my @CRC;
sub crc32_pp {
    my ($s) = @_;
    unless (@CRC) {
        for my $n (0 .. 255) {
            my $c = $n;
            $c = $c & 1 ? 0xEDB88320 ^ ($c >> 1) : $c >> 1 for 1 .. 8;
            $CRC[$n] = $c;
        }
    }
    my $c = 0xFFFFFFFF;
    $c = $CRC[($c ^ $_) & 255] ^ ($c >> 8) for unpack 'C*', $s;
    return $c ^ 0xFFFFFFFF;
}

sub adler32_pp {
    my ($s) = @_;
    my ($a, $b) = (1, 0);
    my $len = length $s;
    for (my $p = 0; $p < $len; $p += 5552) {
        for my $c (unpack 'C*', substr($s, $p, 5552)) { $a += $c; $b += $a }
        $a %= 65521;
        $b %= 65521;
    }
    return ($b << 16) | $a;
}

sub zlib_stored {
    my ($raw) = @_;
    my $o = "\x78\x01";
    my $len = length $raw;
    my $p = 0;
    do {
        my $n = $len - $p > 65535 ? 65535 : $len - $p;
        my $final = $p + $n >= $len ? 1 : 0;
        $o .= pack('Cvv', $final, $n, $n ^ 0xFFFF) . substr($raw, $p, $n);
        $p += $n;
    } while ($p < $len);
    return $o . pack('N', adler32_pp($raw));
}

sub zlib_unstored {    # inflate for "stored" blocks only (when Compress::Zlib is missing)
    my ($z) = @_;
    my $p = 2;
    my $o = '';
    while (1) {
        my $hdr = ord substr($z, $p, 1);
        die "compressed PNG - Compress::Zlib is needed\n" if ($hdr >> 1) & 3;
        my ($n) = unpack 'v', substr($z, $p + 1, 2);
        $o .= substr($z, $p + 5, $n);
        $p += 5 + $n;
        last if $hdr & 1;
    }
    return $o;
}

sub png_chunk {
    my ($t, $d) = @_;
    my $crc = $HAVE_ZLIB ? Compress::Zlib::crc32($t . $d) : crc32_pp($t . $d);
    return pack('N', length $d) . $t . $d . pack('N', $crc);
}

sub write_png {
    my ($file, $img) = @_;
    my ($w, $h, $rows) = @$img;
    my $raw = join '', map { "\0" . $_ } @$rows;
    my $z = $HAVE_ZLIB ? Compress::Zlib::compress($raw, 6) : zlib_stored($raw);
    open my $fh, '>:raw', $file or die "cannot write $file: $!\n";
    print $fh "\x89PNG\r\n\x1a\n", png_chunk('IHDR', pack('NNCCCCC', $w, $h, 8, 6, 0, 0, 0)),
              png_chunk('IDAT', $z), png_chunk('IEND', '');
    close $fh;
}

sub read_png {
    my ($file) = @_;
    my $d = slurp($file);
    die "$file: not a PNG file\n" unless substr($d, 0, 8) eq "\x89PNG\r\n\x1a\n";
    my $p = 8;
    my ($w, $h, $depth, $ct, $il);
    my $idat = '';
    while ($p < length $d) {
        my ($len, $t) = unpack 'Na4', substr($d, $p, 8);
        my $c = substr($d, $p + 8, $len);
        $p += 12 + $len;
        if ($t eq 'IHDR') { ($w, $h, $depth, $ct, undef, undef, $il) = unpack 'NNCCCCC', $c }
        elsif ($t eq 'IDAT') { $idat .= $c }
        elsif ($t eq 'IEND') { last }
    }
    die "$file: only 8-bit PNG is supported (this one is $depth)\n" unless $depth == 8;
    die "$file: interlaced PNG is not supported\n" if $il;
    my %ch = (0 => 1, 2 => 3, 4 => 2, 6 => 4);
    my $bpp = $ch{$ct} or die "$file: colour type $ct is not supported (palette?)\n";
    my $raw = $HAVE_ZLIB ? Compress::Zlib::uncompress($idat) : zlib_unstored($idat);
    die "$file: decompression error\n" unless defined $raw;
    my $stride = $w * $bpp;
    my @prev = (0) x $stride;
    my $prev_is_valid = 1;
    my $prevstr = "\0" x $stride;
    my @rows;
    for my $y (0 .. $h - 1) {
        my $o = $y * ($stride + 1);
        my $ft = ord substr($raw, $o, 1);
        my $line = substr($raw, $o + 1, $stride);
        if ($ft != 0) {
            @prev = unpack 'C*', $prevstr unless $prev_is_valid;
            my @c = unpack 'C*', $line;
            if ($ft == 1) {
                $c[$_] = ($c[$_] + $c[$_ - $bpp]) & 255 for $bpp .. $stride - 1;
            } elsif ($ft == 2) {
                $c[$_] = ($c[$_] + $prev[$_]) & 255 for 0 .. $stride - 1;
            } elsif ($ft == 3) {
                for my $i (0 .. $stride - 1) {
                    my $l = $i >= $bpp ? $c[$i - $bpp] : 0;
                    $c[$i] = ($c[$i] + (($l + $prev[$i]) >> 1)) & 255;
                }
            } elsif ($ft == 4) {
                for my $i (0 .. $stride - 1) {
                    my ($a, $cc) = $i >= $bpp ? ($c[$i - $bpp], $prev[$i - $bpp]) : (0, 0);
                    my $b = $prev[$i];
                    my $pp = $a + $b - $cc;
                    my ($pa, $pb, $pc) = (abs($pp - $a), abs($pp - $b), abs($pp - $cc));
                    my $pr = ($pa <= $pb && $pa <= $pc) ? $a : ($pb <= $pc) ? $b : $cc;
                    $c[$i] = ($c[$i] + $pr) & 255;
                }
            } else { die "$file: bad row filter $ft\n" }
            @prev = @c;
            $prev_is_valid = 1;
            $line = pack 'C*', @c;
        } else {
            $prev_is_valid = 0;
        }
        $prevstr = $line;
        if    ($ct == 2) { $line =~ s/(...)/$1\xff/gs }
        elsif ($ct == 0) { $line =~ s/(.)/$1$1$1\xff/gs }
        elsif ($ct == 4) { $line =~ s/(.)(.)/$1$1$1$2/gs }
        push @rows, $line;
    }
    return [$w, $h, \@rows];
}

# ------------------------------------------------------------------ TGA
sub read_tga {      # type 2 (raw) and 10 (RLE), 24/32 bit
    my ($file) = @_;
    my $d = slurp($file);
    my ($idl, $cmt, $it, $cms, $cml, $cmd, $xo, $yo, $w, $h, $bpp, $desc) = unpack 'CCCvvCvvvvCC', $d;
    die "$file: TGA type $it is not supported (only 2 and 10)\n" unless $it == 2 || $it == 10;
    die "$file: $bpp-bit TGA is not supported (only 24/32)\n" unless $bpp == 24 || $bpp == 32;
    my $bp = $bpp / 8;
    my $p = 18 + $idl + ($cmt ? $cml * int(($cmd + 7) / 8) : 0);
    my $need = $w * $h * $bp;
    my $px;
    if ($it == 2) {
        $px = substr($d, $p, $need);
    } else {
        $px = '';
        while (length($px) < $need) {
            my $c = ord substr($d, $p++, 1);
            my $n = ($c & 127) + 1;
            if ($c & 128) { $px .= substr($d, $p, $bp) x $n; $p += $bp }
            else          { $px .= substr($d, $p, $n * $bp); $p += $n * $bp }
        }
    }
    my @rows;
    for my $y (0 .. $h - 1) {
        my $r = substr($px, $y * $w * $bp, $w * $bp);
        if ($bp == 4) { $r =~ s/(.)(.)(.)(.)/$3$2$1$4/gs }
        else          { $r =~ s/(.)(.)(.)/$3$2$1\xff/gs }
        push @rows, $r;
    }
    @rows = reverse @rows unless $desc & 0x20;    # TGA is bottom-up by default
    return [$w, $h, \@rows];
}

sub write_tga {     # like the game files: type 2, 32 bit, desc 0x08 (bottom-up), TGA 2.0 footer
    my ($file, $img) = @_;
    my ($w, $h, $rows) = @$img;
    open my $fh, '>:raw', $file or die "cannot write $file: $!\n";
    print $fh pack('CCCvvCvvvvCC', 0, 0, 2, 0, 0, 0, 0, 0, $w, $h, 32, 8);
    for my $r (reverse @$rows) { (my $t = $r) =~ s/(.)(.)(.)(.)/$3$2$1$4/gs; print $fh $t }
    print $fh pack('VV', 0, 0), "TRUEVISION-XFILE.\0";
    close $fh;
}

sub write_img { my ($f, $img) = @_; return $f =~ /\.tga$/i ? write_tga($f, $img) : write_png($f, $img) }

sub load_any {
    my ($f, $mip) = @_;
    return read_png($f) if $f =~ /\.png$/i;
    return read_tga($f) if $f =~ /\.tga$/i;
    return decode_level(read_dds($f), $mip || 0);
}

sub opts {
    my ($args) = @_;
    my %o;
    my @rest;
    while (@$args) {
        my $a = shift @$args;
        if    ($a eq '--mip')  { $o{mip} = shift @$args }
        elsif ($a eq '--rect') { $o{rect} = [ split /,/, shift @$args ] }
        elsif ($a eq '--grid') { $o{grid} = shift @$args }
        else                   { push @rest, $a }
    }
    @$args = @rest;
    return \%o;
}

# ------------------------------------------------------------------ commands
my $DDS_USAGE = <<'EOT';
usage:
  perl tools/dds.pl info    file.dds [...]
  perl tools/dds.pl topng   in.(dds|png|tga) out.(png|tga) [scale] [--mip N] [--rect x,y,w,h] [--grid N]
  perl tools/dds.pl frompng in.(png|tga) out.dds [DXT5|DXT1]
  perl tools/dds.pl compare a.(dds|png) b.(dds|png) [--mip N]

info     header, format, mip chain, expected vs real file size
topng    decode one mip (default 0) to PNG/TGA; scale = integer shrink factor,
         --rect crops (mip coordinates), --grid draws a coordinate grid
frompng  encode PNG/TGA to DXT5 (default) or DXT1 with a full mip chain
compare  per-channel MAE, max error and PSNR of two images of the same size
EOT

sub dds_main {
    my $cmd = shift @ARGV // '';
    my $t0 = time;
    if ($cmd eq 'info') {
        for my $f (@ARGV) {
            my $x = read_dds($f);
            printf "%s\n  %dx%d  format %s%s  mips %d  (flags 0x%08X caps 0x%08X pitch/linsize %d depth %d)\n",
                $f, $x->{w}, $x->{h}, $x->{fmt}, ($x->{dxgi} ? " (DX10 dxgi $x->{dxgi})" : ''),
                $x->{nmips}, $x->{flags}, $x->{caps}, $x->{pitch}, $x->{depth};
            printf "  pixelformat flags 0x%X fourcc '%s' bits %d masks %08X %08X %08X %08X\n",
                $x->{pf_flags}, ($x->{pf_flags} & 4 ? $x->{fourcc_s} : ''), $x->{bits},
                @{$x}{qw(rmask gmask bmask amask)};
            printf "  file size %d, expected %d%s\n", $x->{filesize}, $x->{end},
                $x->{filesize} == $x->{end} ? ' (OK)' : ' (MISMATCH!)';
            print '  mips: ', join(' ', map { "$_->{w}x$_->{h}" } @{ $x->{levels} }), "\n";
        }
    } elsif ($cmd eq 'topng') {
        my $o = opts(\@ARGV);
        my ($in, $out, $scale) = @ARGV;
        die "usage: dds.pl topng in.dds out.png [scale] [--mip N] [--rect x,y,w,h] [--grid N]\n" unless $out;
        my $img = load_any($in, $o->{mip});
        my $t1 = time;
        $img = crop($img, @{ $o->{rect} }) if $o->{rect};
        $img = downscale($img, $scale) if $scale && $scale > 1;
        grid($img, $o->{grid}, ($o->{rect} ? @{ $o->{rect} }[0, 1] : (0, 0)), $scale || 1) if $o->{grid};
        my $t2 = time;
        write_img($out, $img);
        printf "%s -> %s  %dx%d  (decode %.1fs, scale %.1fs, write %.1fs)\n", $in, $out, $img->[0], $img->[1],
            $t1 - $t0, $t2 - $t1, time - $t2;
    } elsif ($cmd eq 'frompng') {
        my ($in, $out, $fmt) = @ARGV;
        die "usage: dds.pl frompng in.png out.dds [DXT5|DXT1]\n" unless $out;
        $fmt = uc($fmt // 'DXT5');
        die "format: DXT5 or DXT1\n" unless $fmt eq 'DXT5' || $fmt eq 'DXT1';
        my $img = load_any($in);
        my $t1 = time;
        my (@lv, @data);
        my ($tm, $te) = (0, 0);
        while (1) {
            push @lv, $img;
            my $a = time;
            push @data, encode_level($img, $fmt);
            $te += time - $a;
            last if $img->[0] == 1 && $img->[1] == 1;
            $a = time;
            $img = halve($img);
            $tm += time - $a;
        }
        write_dds($out, $fmt, \@lv, \@data);
        printf "%s -> %s  %dx%d %s, %d mips  (read %.1fs, encode %.1fs, mips %.1fs)\n", $in, $out,
            $lv[0][0], $lv[0][1], $fmt, scalar @lv, $t1 - $t0, $te, $tm;
    } elsif ($cmd eq 'compare') {
        my $o = opts(\@ARGV);
        my ($fa, $fb) = @ARGV;
        die "usage: dds.pl compare a b [--mip N]\n" unless $fb;
        my $A = load_any($fa, $o->{mip});
        my $B = load_any($fb, $o->{mip});
        die "different sizes $A->[0]x$A->[1] vs $B->[0]x$B->[1]\n" if $A->[0] != $B->[0] || $A->[1] != $B->[1];
        my @sum = (0, 0, 0, 0);
        my @mx = (0, 0, 0, 0);
        my $sq = 0;
        for my $y (0 .. $A->[1] - 1) {
            my @a = unpack 'C*', $A->[2][$y];
            my @b = unpack 'C*', $B->[2][$y];
            for my $i (0 .. $#a) {
                my $d = abs($a[$i] - $b[$i]);
                $sum[$i & 3] += $d;
                $mx[$i & 3] = $d if $d > $mx[$i & 3];
                $sq += $d * $d;
            }
        }
        my $n = $A->[0] * $A->[1];
        my $mse = $sq / ($n * 4);
        printf "MAE R %.3f G %.3f B %.3f A %.3f | max R %d G %d B %d A %d | PSNR %.2f dB\n",
            (map { $_ / $n } @sum), @mx, $mse ? 10 * log(255 * 255 / $mse) / log(10) : 99;
    } elsif ($cmd =~ /^(-h|--help|help)$/) {
        print $DDS_USAGE;
        return 0;
    } else {
        print STDERR $DDS_USAGE;
        return 2;
    }
    printf "time: %.1fs\n", time - $t0 unless $cmd eq 'info';
    return 0;
}

# Run as a script; stay quiet when loaded with do/require.
exit dds_main() unless caller;
1;
