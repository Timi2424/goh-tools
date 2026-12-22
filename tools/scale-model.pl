#!/usr/bin/perl
# scale-model.pl - a scaled copy of a GEM2 model (.mdl + its .ply meshes), e.g. a bigger trench.
#
#   perl tools/scale-model.pl <pak> <.mdl path in the pak> <scale|sx,sy,sz> <output folder> <prefix>
#
# Example (mortar pit x1.15, the copy next to the original so the .mtl textures are found):
#   perl tools/scale-model.pl ".../resource/entity/landscape.pak" \
#        landscape/cut_entity/trenches/dirt/trench_dirt_mortar_engineer/trench_dirt_mortar_engineer.mdl \
#        1.15 <mod>/resource/entity/landscape/cut_entity/trenches/dirt/trench_dirt_mortar_engineer my_x115
#
# Result: <prefix>.mdl + <prefix>_<file>.ply in the output folder. Put the copies NEXT TO the
# original (same virtual folder) - materials in .ply/.mtl are named without a path and are looked
# up in the model's folder (a model copy in another folder = a "1M" checkerboard instead of textures).
#
# Uniform scale - the .mdl (text): offsets are scaled, rotations are not: {Position x y z}, the last
# row of {matrix34}, {center}/{extent} of obstacles, {vertex} of areas (the trench outline),
# {radius}, {box}. .vol (polyhedral volumes) are NOT supported in this mode - the script stops if
# the model has them.
# The .ply (EPLY, see docs/tips.md): BNDS (6 floats) and the position of every vertex (first 12 B of
# a VERT record) times the scale; normals, uv and the rest unchanged (uniform scaling keeps
# directions).
#
# Per-axis scale (sx,sy,sz): see scale_axes() below - bones, volumes, obb2 obstacles and areas.

use strict;
use warnings;
use File::Path qw(make_path);
use File::Basename qw(basename);
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Pak;    # reads the pak in Perl (no unzip process per file)

my $USAGE = <<'U';
usage: perl tools/scale-model.pl [--tag NAME] <pak> <.mdl in the pak> <scale|sx,sy,sz> <output folder> <prefix>

Writes <prefix>.mdl and <prefix>_<mesh>.ply (and _<volume>.vol in per-axis mode)
into the output folder. Put the output next to the original model's folder so
textures resolve. The .mdl starts with a comment "; NAME: <source> x<scale>";
NAME defaults to the script name (--tag keeps files made by an older name
byte-identical).
U
if (@ARGV && $ARGV[0] =~ /^(-h|--help)$/) { print $USAGE; exit 0 }
# The header comment written into the .mdl names the script that made it.
my $ME = basename($0);
if (@ARGV >= 2 && $ARGV[0] eq '--tag') { (undef, $ME) = splice @ARGV, 0, 2 }
my ($PAK, $MDL, $S, $OUT, $PREFIX) = @ARGV;
unless ($PREFIX) { print STDERR $USAGE; exit 2 }

if ($S =~ /,/) {    # separate scale per axis - the model-tree mode (below, after the functions)
    my @s = split /,/, $S;
    die "per-axis scale: three numbers > 0 (sx,sy,sz)\n" unless @s == 3 && !grep { !/^\d*\.?\d+$/ || $_ <= 0 } @s;
    scale_axes(@s);
    exit 0;
}
die "the scale must be a number > 0\n" unless $S =~ /^\d*\.?\d+$/ && $S > 0;

sub from_pak {
    my ($entry) = @_;
    my $t = GOH::Pak::read_file($PAK, $entry);
    die "$entry is empty in $PAK\n" unless length $t;
    return $t;
}
sub l { my $v = $_[0] * $S; my $t = sprintf '%.4f', $v; $t =~ s/\.?0+$//; $t eq '-0' ? '0' : $t }
my $NUM = qr/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/;

my ($dir) = $MDL =~ m{^(.*)/[^/]+$} or die "bad .mdl path (expected folder/name.mdl)\n";
my $m = from_pak($MDL);
die "the model has .vol volumes - not supported with a uniform scale (use sx,sy,sz)\n" if $m =~ /"[^"]+\.vol"/;

my %n;
$n{position} = ($m =~ s/\{Position\s+($NUM)\s+($NUM)\s+($NUM)\s*\}/'{Position ' . join(' ', map { l($_) } $1, $2, $3) . '}'/gie);
$n{matrix34} = ($m =~ s/(\{matrix34\s+(?:$NUM\s+){9})($NUM)(\s+)($NUM)(\s+)($NUM)/$1 . l($2) . $3 . l($4) . $5 . l($6)/ge);
for my $k (qw(center extent vertex)) {
    $n{$k} = ($m =~ s/\{$k\s+($NUM)\s+($NUM)\s*\}/"{$k " . l($1) . ' ' . l($2) . '}'/ge);
}
$n{radius} = ($m =~ s/\{radius\s+($NUM)\s*\}/'{radius ' . l($1) . '}'/ge);
$n{box} = ($m =~ s/\{box\s+($NUM)\s+($NUM)\s+($NUM)\s*\}/'{box ' . join(' ', map { l($_) } $1, $2, $3) . '}'/ge);

my %ply;
$m =~ s/\{VolumeView\s+"([^"\/]+\.ply)"/$ply{$1} = "${PREFIX}_$1"; qq({VolumeView "$ply{$1}")/ge;
die "the model has no VolumeView *.ply\n" unless %ply;
$m = "; $ME: $MDL x$S\r\n" . $m;

make_path($OUT);
open my $o, '>:raw', "$OUT/$PREFIX.mdl" or die "$OUT/$PREFIX.mdl: $!";
print $o $m;
close $o;
print "  $PREFIX.mdl: ", join(', ', map { "$_ $n{$_}" } grep { $n{$_} } sort keys %n), "\n";

for my $p (sort keys %ply) {
    my $d = from_pak("$dir/$p");
    die "$p: not an EPLY mesh\n" unless substr($d, 0, 4) eq 'EPLY';
    my $pos = 4;
    my $verts = 0;
    while ($pos < length $d) {
        my $tag = substr($d, $pos, 4);
        $pos += 4;
        if ($tag eq 'BNDS') {
            substr($d, $pos, 24) = pack 'f<6', map { $_ * $S } unpack 'f<6', substr($d, $pos, 24);
            $pos += 24;
        } elsif ($tag eq 'SKIN') {
            my $n = unpack 'V', substr($d, $pos, 4);
            $pos += 4;
            for (1 .. $n) { my $len = ord substr($d, $pos, 1); $pos += 1 + $len }
        } elsif ($tag eq 'MESH') {
            my ($fl, $ff, $fc, $x) = unpack 'V4', substr($d, $pos, 16);
            $pos += 16;
            $pos += 4 if $x & 0x200;
            my $len = ord substr($d, $pos, 1);
            $pos += 1 + $len;
            if ($d =~ /^.{4}BNDS.{24}SKIN/s) { my $k = ord substr($d, $pos, 1); $pos += 1 + $k }
        } elsif ($tag eq 'VERT') {
            my ($n, $stride) = unpack 'Vv', substr($d, $pos, 6);
            $pos += 8;
            for my $i (0 .. $n - 1) {
                my $q = $pos + $i * $stride;
                substr($d, $q, 12) = pack 'f<3', map { $_ * $S } unpack 'f<3', substr($d, $q, 12);
            }
            $pos += $n * $stride;
            $verts += $n;
        } elsif ($tag eq 'INDX') {
            my $n = unpack 'V', substr($d, $pos, 4);
            $pos += 4 + 2 * $n;
            last;    # then MROR/ADJA/a second EPLY - no geometry to scale (as in preview.pl)
        } else {
            die "$p: unknown block '$tag' before INDX (offset " . ($pos - 4) . ")\n";
        }
    }
    die "$p: no vertices\n" unless $verts;
    open my $w, '>:raw', "$OUT/$ply{$p}" or die "$OUT/$ply{$p}: $!";
    print $w $d;
    close $w;
    printf "  %s: %d vertices x%s\n", $ply{$p}, $verts, $S;
}

# ---------------------------------------------------------------------------------------------
# Separate scale per axis (sx,sy,sz in entity space), e.g. a longer trench: only the length,
# width and depth unchanged. The model is read as a {...} tree, because bones rotated about z mix
# x and y: for a bone with world rotation W (rows = local axes, p_world = p_local*W) a local point
# goes through L = W*S*W^T. Bone rotations stay, offsets go through the parent's L.
# Volumes: {box} - the size along local axis i times |axis_i*S| (a box has no shear);
# {polyhedron "x.vol"} - the .vol vertices through the volume's L (a .vol copy with the prefix).
# .vol (EVLM): VERT n + n*3 float, INDX, SIDE (face numbers) - geometry only in VERT.
# obb2 obstacles and areas are in entity space: centre/vertices times (sx,sy), axis = direction of
# axis*S, half-sizes times the length of the scaled axis and its perpendicular. Normals in the
# .ply unchanged.
sub scale_axes {
    my @S = @_;
    my $N = qr/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/;
    my ($dir) = $MDL =~ m{^(.*)/[^/]+$} or die "bad .mdl path (expected folder/name.mdl)\n";
    my $text = from_pak($MDL);
    my $crlf = $text =~ /\r\n/;

    # tree: node = [items], item = string or node
    my @tok = $text =~ /(;[^\n]*|\{|\}|"[^"]*"|[^\s{}"]+)/g;
    my $root = [];
    my @stack = ($root);
    for my $t (@tok) {
        next if $t =~ /^;/;
        if ($t eq '{') { my $w = []; push @{ $stack[-1] }, $w; push @stack, $w }
        elsif ($t eq '}') { pop @stack; die "unbalanced braces\n" unless @stack }
        else { push @{ $stack[-1] }, $t }
    }
    die "unclosed braces\n" if @stack != 1;
    my $name = sub { lc($_[0][0] // '') };
    my $kids = sub { my ($w, $n) = @_; grep { ref && lc($_->[0]) eq $n } @$w };
    my $nums = sub { [ grep { /^$N$/ } @{ $_[0] }[1 .. $#{ $_[0] }] ] };
    my $f = sub { my $t = sprintf '%.4f', $_[0]; $t =~ s/\.?0+$//; $t eq '-0' ? '0' : $t };

    # 3x3 matrices (rows), row vectors
    my $mm = sub { my ($a, $b) = @_; [ map { my $i = $_; [ map { my $j = $_; $a->[$i][0] * $b->[0][$j] + $a->[$i][1] * $b->[1][$j] + $a->[$i][2] * $b->[2][$j] } 0 .. 2 ] } 0 .. 2 ] };
    my $tr = sub { my $a = shift; [ map { my $i = $_; [ map { $a->[$_][$i] } 0 .. 2 ] } 0 .. 2 ] };
    my $vm = sub { my ($v, $a) = @_; [ map { my $j = $_; $v->[0] * $a->[0][$j] + $v->[1] * $a->[1][$j] + $v->[2] * $a->[2][$j] } 0 .. 2 ] };
    my $Sm = [[$S[0], 0, 0], [0, $S[1], 0], [0, 0, $S[2]]];
    my $L = sub { my $W = shift; $mm->($mm->($W, $Sm), $tr->($W)) };
    my $I = [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
    my $len = sub { my $v = $vm->($_[0], $Sm); sqrt($v->[0]**2 + $v->[1]**2 + $v->[2]**2) };

    # rotation and offset of a node (orientation / matrix34 / Position); returns [R, ref to the offset numbers]
    my $rt = sub {
        my $w = shift;
        my $R = $I;
        my $t;
        for my $c (grep { ref } @$w) {
            my $n = $name->($c);
            my @l = @{ $nums->($c) };
            if ($n eq 'orientation' && @l == 9) { $R = [[@l[0..2]], [@l[3..5]], [@l[6..8]]] }
            elsif ($n eq 'matrix34' && @l == 12) { $R = [[@l[0..2]], [@l[3..5]], [@l[6..8]]]; $t = $c }
            elsif ($n eq 'position' && @l == 3) { $t = $c }
        }
        return ($R, $t);
    };
    my $shift = sub {   # the last 3 numbers of node t (matrix34/Position) times a matrix
        my ($t, $M) = @_;
        return unless $t;
        my @ix = grep { $t->[$_] =~ /^$N$/ } 1 .. $#$t;
        my @o = @ix[-3 .. -1];
        my $v = $vm->([ map { $t->[$_] } @o ], $M);
        $t->[$o[$_]] = $f->($v->[$_]) for 0 .. 2;
    };

    my (%Lbone, %Wbone, %ply);
    my $bone;
    $bone = sub {
        my ($w, $Wr) = @_;
        my ($R, $t) = $rt->($w);
        $shift->($t, $L->($Wr));
        my $W = $mm->($R, $Wr);
        my $nm = ($w->[1] // '') =~ s/"//gr;
        $Wbone{$nm} = $W;
        $Lbone{$nm} = $L->($W);
        for my $vv ($kids->($w, 'volumeview')) {
            my ($p) = grep { !ref && /\.ply"$/i } @$vv or next;
            (my $file = $p) =~ s/"//g;
            die "VolumeView with a path is not supported: $file\n" if $file =~ m{/};
            $ply{$file} = $Lbone{$nm};
            $vv->[ (grep { $vv->[$_] eq $p } 0 .. $#$vv)[0] ] = qq{"${PREFIX}_$file"};
        }
        $bone->($_, $W) for $kids->($w, 'bone');
    };
    for my $sk ($kids->($root, 'skeleton')) { $bone->($_, $I) for $kids->($sk, 'bone') }
    die "the model has no bones with a .ply\n" unless %ply;

    my %vol;
    for my $v ($kids->($root, 'volume')) {
        my ($b) = $kids->($v, 'bone');
        my $bn = ($b ? $b->[1] : '') =~ s/"//gr;
        my $Wb = $Wbone{$bn} // $I;
        my $Lb = $Lbone{$bn} // $Sm;
        my ($R, $t) = $rt->($v);
        $shift->($t, $Lb);
        my $Wv = $mm->($R, $Wb);
        if (my ($box) = $kids->($v, 'box')) {
            my @ix = grep { $box->[$_] =~ /^$N$/ } 1 .. $#$box;
            $box->[$ix[$_]] = $f->($box->[$ix[$_]] * $len->($Wv->[$_])) for 0 .. 2;
        }
        if (my ($ph) = $kids->($v, 'polyhedron')) {
            (my $file = $ph->[1]) =~ s/"//g;
            $vol{$file} = $L->($Wv);
            $ph->[1] = qq{"${PREFIX}_$file"};
        }
    }
    for my $o ($kids->($root, 'obstacle')) {
        for my $b ($kids->($o, 'obb2')) {
            my ($c) = $kids->($b, 'center');
            my ($e) = $kids->($b, 'extent');
            my ($a) = $kids->($b, 'axis');
            my @a = @{ $nums->($a) };
            my @e = @{ $nums->($e) };
            my $la = sqrt(($a[0] * $S[0])**2 + ($a[1] * $S[1])**2);
            my $lp = sqrt(($a[1] * $S[0])**2 + ($a[0] * $S[1])**2);
            my $na = sqrt($a[0]**2 + $a[1]**2) || 1;
            $la /= $na;
            $lp /= $na;
            @$c[1, 2] = ($f->($c->[1] * $S[0]), $f->($c->[2] * $S[1]));
            @$e[1, 2] = ($f->($e[0] * $la), $f->($e[1] * $lp));
            @$a[1, 2] = map { $f->($_ / ($la * $na)) } ($a[0] * $S[0], $a[1] * $S[1]);
        }
    }
    for my $ar ($kids->($root, 'area')) {
        for my $p (grep { ref } @$ar) {
            for my $v ($kids->($p, 'vertex')) { @$v[1, 2] = ($f->($v->[1] * $S[0]), $f->($v->[2] * $S[1])) }
            for my $r ($kids->($p, 'radius')) { $r->[1] = $f->($r->[1] * ($S[0] > $S[1] ? $S[0] : $S[1])) }
        }
    }

    # write the tree back
    my $eol = $crlf ? "\r\n" : "\n";
    my $emit;
    $emit = sub {
        my ($w, $depth) = @_;
        my @words = grep { !ref } @$w;
        my @sub   = grep { ref } @$w;
        my $s = "\t" x $depth . '{' . join(' ', @words);
        return "$s}$eol" unless @sub;
        return $s . $eol . join('', map { $emit->($_, $depth + 1) } @sub) . "\t" x $depth . "}$eol";
    };
    make_path($OUT);
    my $out = "; $ME: $MDL x$S[0],$S[1],$S[2]$eol" . join('', map { ref ? $emit->($_, 0) : () } @$root);
    open my $o, '>:raw', "$OUT/$PREFIX.mdl" or die "$OUT/$PREFIX.mdl: $!";
    print $o $out;
    close $o;
    print "  $PREFIX.mdl: ", scalar(keys %ply), " .ply, ", scalar(keys %vol), " .vol\n";

    for my $p (sort keys %ply) {
        my $d = from_pak("$dir/$p");
        my $M = $ply{$p};
        die "$p: not an EPLY mesh\n" unless substr($d, 0, 4) eq 'EPLY';
        my ($pos, $verts, $bnds, @min, @max) = (4, 0);
        while ($pos < length $d) {
            my $tag = substr($d, $pos, 4);
            $pos += 4;
            if ($tag eq 'BNDS') { $bnds = $pos; $pos += 24 }
            elsif ($tag eq 'SKIN') {
                my $n = unpack 'V', substr($d, $pos, 4);
                $pos += 4;
                for (1 .. $n) { my $k = ord substr($d, $pos, 1); $pos += 1 + $k }
            }
            elsif ($tag eq 'MESH') {
                my ($fl, $ff, $fc, $x) = unpack 'V4', substr($d, $pos, 16);
                $pos += 16;
                $pos += 4 if $x & 0x200;
                my $k = ord substr($d, $pos, 1);
                $pos += 1 + $k;
                if ($d =~ /^.{4}BNDS.{24}SKIN/s) { my $k2 = ord substr($d, $pos, 1); $pos += 1 + $k2 }
            } elsif ($tag eq 'VERT') {
                my ($n, $stride) = unpack 'Vv', substr($d, $pos, 6);
                $pos += 8;
                for my $i (0 .. $n - 1) {
                    my $q = $pos + $i * $stride;
                    my $v = $vm->([ unpack 'f<3', substr($d, $q, 12) ], $M);
                    substr($d, $q, 12) = pack 'f<3', @$v;
                    for (0 .. 2) {
                        $min[$_] = $v->[$_] if !defined $min[$_] || $v->[$_] < $min[$_];
                        $max[$_] = $v->[$_] if !defined $max[$_] || $v->[$_] > $max[$_];
                    }
                }
                $pos += $n * $stride;
                $verts += $n;
            } elsif ($tag eq 'INDX') { last }
            else { die "$p: unknown block '$tag' before INDX\n" }
        }
        die "$p: no vertices\n" unless $verts;
        substr($d, $bnds, 24) = pack 'f<6', @min, @max if defined $bnds;
        open my $w, '>:raw', "$OUT/${PREFIX}_$p" or die "$OUT/${PREFIX}_$p: $!";
        print $w $d;
        close $w;
        printf "  %s: %d vertices\n", "${PREFIX}_$p", $verts;
    }
    for my $p (sort keys %vol) {
        my $d = from_pak("$dir/$p");
        my $M = $vol{$p};
        die "$p: not an EVLM/VERT volume\n" unless substr($d, 0, 8) eq 'EVLMVERT';
        my $n = unpack 'V', substr($d, 8, 4);
        for my $i (0 .. $n - 1) {
            my $q = 12 + 12 * $i;
            substr($d, $q, 12) = pack 'f<3', @{ $vm->([ unpack 'f<3', substr($d, $q, 12) ], $M) };
        }
        die "$p: no INDX after the vertices\n" unless substr($d, 12 + 12 * $n, 4) eq 'INDX';
        open my $w, '>:raw', "$OUT/${PREFIX}_$p" or die "$OUT/${PREFIX}_$p: $!";
        print $w $d;
        close $w;
        printf "  %s: %d vertices\n", "${PREFIX}_$p", $n;
    }
}
