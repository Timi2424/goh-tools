#!/usr/bin/perl
# preview.pl - render GEM2 models (Gates of Hell) to a PNG, without starting the game.
#
#   perl tools/preview.pl <entity> [-o file.png] [options]       one entity
#   perl tools/preview.pl --assembly file.txt [-o file.png]      several entities with position/rotation/scale
#   perl tools/preview.pl --info <entity>                        text description only (bones, obstacles, BNDS)
#   perl tools/preview.pl --find <regex>                         paths in the paks
#   perl tools/preview.pl --show <path>                          print a text file from a pak (.mdl/.def/.mtl)
#
# <entity>: a path inside a pak (landscape/.../trench_modular.mdl or .def), a short name
#           (trench_modular - looks for <name>.def / .mdl in every pak) or a file on disk
#           (.def/.mdl/.ply; files that are not next to it are looked up in the paks by the part
#           after resource/entity/).
# Sources (first one wins): --source <pak|folder> (repeatable), the loose files and paks of the
#           mods (--mod <workshop id|folder>, repeatable; default: preview_mods or mod from
#           goh-tools.conf; --no-mod turns them off), then the game's resource/entity/*.pak.
#
# Options: -o file.png  --width 1600  --ss 2 (supersampling)  --grid N (grid step)
#          --hide <regex> (hide meshes whose file/bone matches)  --bones 0|1|<name regex>
#          --volumes 0|1  --obstacles 0|1  --title "..."  --no-placer (do not add {placer} entities)
#          --elevation +y|-y|+x|-x (which side the elevation looks from, default +y)
#          --section V  (elevation: hide triangles lying entirely in front of the plane axis=V,
#                        e.g. --elevation +y --section -12: a pillbox embrasure wall from inside)
#
# Assembly file (# comment; a line = entity + numbers x y z rot scale, or key=value):
#   title Plot position v1
#   grid 10
#   trench_modular   x=0   y=0   rot=0
#   trench_modular   108 0 0 90
#   trench_modular   x=-29 y=-59 anchor=body       (x,y is where the centre of obstacle "body" lands)
#   netting_square   x=54 y=54 z=-6 scale=1.6 name=net
#   trench_modular   on=1:land rot=180             (position relative to bone "land" of instance 1)
# rot = degrees about z; positive turns +x towards +y (in the top view, where +y points down,
# that is clockwise). Keys: x y z rot scale (s, or sx,sy,sz) on name anchor=<obstacle|bone|x,y[,z]>
# (the point of the entity that must land on x y z) bones=0|1 volumes=0|1 obstacles=0|1 hide=<regex>.
# Directives: title, grid, bones, volumes, obstacles, hide, width, elevation, section.
# The Polish keywords from before 0.1.0 still work (tytul, siatka, obr, skala, na, kotwica, nazwa,
# kosci, bryly, przeszkody, bez, szer, elewacja, przekroj).
#
# Coordinates: model units, z up. Bones exported from 3ds Max flip y (orientation 1 0 0 / 0 -1 0 /
# 0 0 1), so the engine is left-handed: the top view draws +x to the right and +y DOWN - then the
# image is not a mirror of what you see in the game.
# Bone matrices: rows = local axes in the parent's space (p' = p*R + t), as in DirectX.
# The EPLY format and the rest: docs/tips.md, section "Model preview".
#
# Text labels need ffmpeg and a monospace TTF font (default: Consolas on Windows, DejaVu Sans
# Mono on Linux; GOH_FONT or "font" in goh-tools.conf to choose). Without them the image is
# rendered without labels.

use strict;
use warnings;
use utf8;
use POSIX qw(floor ceil);
use Compress::Zlib ();
use File::Basename qw(dirname basename);
use List::Util qw(sum0);
use Time::HiRes qw(time);
BEGIN { $0 =~ tr{\\}{/} if $^O eq 'cygwin' || $^O eq 'msys' }   # Git's perl + "tools\x.pl"
use FindBin;
use lib "$FindBin::RealBin/../lib";
use GOH::Config;
use GOH::Pak;

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';
@ARGV = map { utf8::is_utf8($_) ? $_ : do { my $s = $_; utf8::decode($s); $s } } @ARGV;

my $T0 = time;

my $USAGE = <<'U';
usage: perl tools/preview.pl <entity> [-o file.png] [options]
       perl tools/preview.pl --assembly file.txt [-o file.png]
       perl tools/preview.pl --info <entity>
       perl tools/preview.pl --find <regex>
       perl tools/preview.pl --show <path in pak>

Renders a top view, an elevation and two isometric views of a model (.def/.mdl/.ply)
with bones, obstacles, areas and volumes, plus a legend. Options:
  -o file.png        output (default preview-<name>.png in the current folder)
  --source X         extra pak or folder to read first (repeatable)
  --mod X            mod (Workshop id or folder) to read before the game (repeatable)
  --no-mod           do not read the configured mods
  --width N  --ss N  --grid N  --title T  --hide REGEX  --no-placer
  --bones 0|1|REGEX  --volumes 0|1  --obstacles 0|1
  --elevation +y|-y|+x|-x  --section V
The comment block at the top of tools/preview.pl documents the assembly format.
U

# ------------------------------------------------------------------ options
my %O = (width => 1600, ss => 2, bones => undef, volumes => undef, obstacles => undef, mods => 1);
my (@sources, @args, @hide, @mods);
my %OPT_ALIAS = (szer => 'width', siatka => 'grid', kosci => 'bones', bryly => 'volumes',
                 przeszkody => 'obstacles', tytul => 'title', elewacja => 'elevation', przekroj => 'section');
while (@ARGV) {
    my $a = shift @ARGV;
    if    ($a =~ /^(-h|--help)$/)                 { print $USAGE; exit 0 }
    elsif ($a eq '-o')                            { $O{o} = shift @ARGV }
    elsif ($a =~ /^--(assembly|zlozenie)$/)       { $O{assembly} = shift @ARGV }
    elsif ($a eq '--info')                        { $O{info} = 1 }
    elsif ($a =~ /^--(find|szukaj)$/)             { $O{find} = shift @ARGV }
    elsif ($a =~ /^--(show|pokaz)$/)              { $O{show} = shift @ARGV }
    elsif ($a =~ /^--(source|zrodlo)$/)           { push @sources, shift @ARGV }
    elsif ($a eq '--mod')                         { push @mods, shift @ARGV }
    elsif ($a =~ /^--(no-mod|bez-hortena)$/)      { $O{mods} = 0 }
    elsif ($a =~ /^--(no-placer|bez-placer)$/)    { $O{no_placer} = 1 }
    elsif ($a =~ /^--(hide|bez)$/)                { push @hide, shift @ARGV }
    elsif ($a =~ /^--(width|ss|grid|bones|volumes|obstacles|title|elevation|section)$/) { $O{$1} = shift @ARGV }
    elsif ($a =~ /^--(\w+)$/ && $OPT_ALIAS{$1})   { $O{ $OPT_ALIAS{$1} } = shift @ARGV }
    elsif ($a =~ /^-/)                            { die "unknown option $a (see --help)\n" }
    else                                          { push @args, $a }
}

my $GAME = GOH::Config::game_dir();
unless (@mods) {
    my $cfg = GOH::Config::get('preview_mods') // GOH::Config::get('mod') // '';
    @mods = grep { length } split /\s*,\s*/, $cfg;
}
@mods = () unless $O{mods};
my @MOD_DIRS = grep { defined } map { GOH::Config::mod_dir($_) } @mods;

# ------------------------------------------------------------------ sources and file index
my (@SRC, %IDX);    # %IDX: lc path in the pak -> [source, key]

sub add_source {
    my ($p) = @_;
    if (-d $p) {
        my $root = -d "$p/resource/entity" ? "$p/resource/entity" : $p;
        my $s = { type => 'dir', root => $root, name => "$root (loose)" };
        push @SRC, $s;
        my @stack = ($root);
        while (my $d = shift @stack) {
            opendir my $dh, $d or next;
            for my $f (readdir $dh) {
                next if $f eq '.' || $f eq '..' || $f =~ /\.pak$/i;
                my $full = "$d/$f";
                if (-d $full) { push @stack, $full; next }
                my $rel = substr($full, length($root) + 1);
                $IDX{lc $rel} //= [$s, $full];
            }
        }
    } elsif ($p =~ /\.pak$/i && -f $p) {
        my $z = GOH::Pak::open_pak($p);
        my $s = { type => 'zip', pak => $p, name => $p };
        push @SRC, $s;
        $IDX{$_} //= [$s, $z->{e}{$_}[4]] for keys %{ $z->{e} };
    } else {
        warn "skipping source $p (neither a folder nor a pak)\n";
    }
}

sub paks_in { my ($d) = @_; opendir my $dh, $d or return (); return map { "$d/$_" } sort grep { /\.pak$/i } readdir $dh }

sub load_sources {
    return if @SRC;
    add_source($_) for @sources;
    for my $r (@MOD_DIRS, ($GAME ? ($GAME) : ())) {    # loose files beat the paks of the same mod
        my $e = "$r/resource/entity";
        my @dirs;
        if (opendir my $dh, $e) { @dirs = grep { !/^\./ && -d "$e/$_" } readdir $dh }
        add_source($e) if @dirs;
        add_source($_) for paks_in($e);
    }
    die "no sources (game paks not found - run 'goh config', or pass --source)\n" unless @SRC;
}

sub norm_entity_path {
    my ($p) = @_;
    $p =~ tr{\\}{/};
    $p =~ s{^/+}{};
    $p =~ s{^(?:resource/)?entity/}{}i;
    my @o;
    for (split m{/+}, $p) { next if $_ eq '.'; if ($_ eq '..') { pop @o } else { push @o, $_ } }
    return join '/', @o;
}

# vpath: "pak:<path>" or "file:<path on disk>"
sub read_vp {
    my ($vp) = @_;
    if ($vp =~ /^file:(.*)$/s) {
        open my $fh, '<:raw', $1 or return undef;
        local $/;
        my $d = <$fh>;
        return $d;
    }
    my ($p) = $vp =~ /^pak:(.*)$/s;
    my $hit = $IDX{lc $p} or return undef;
    my ($s, $k) = @$hit;
    if ($s->{type} eq 'dir') { return read_vp("file:$k") }
    return GOH::Pak::read_file($s->{pak}, $k);
}

sub source_of {
    my ($vp) = @_;
    return 'disk' if $vp =~ /^file:/;
    my ($p) = $vp =~ /^pak:(.*)/;
    my $h = $IDX{lc $p};
    return $h ? basename($h->[0]{name}) : '?';
}

# a file named relative to another one (VolumeView, extension, .mtl)
sub beside {
    my ($vp, $rel) = @_;
    $rel =~ tr{\\}{/};
    if ($vp =~ /^file:(.*)$/s) {
        my $full = $1;
        my $dir = dirname($full);
        my $cand = $rel =~ m{^/} ? undef : "$dir/$rel";
        return "file:$cand" if defined $cand && -f $cand;
        if ($full =~ m{resource/entity/(.*)$}i) {
            my $pd = dirname($1);
            my $p = $rel =~ m{^/} ? norm_entity_path($rel) : norm_entity_path("$pd/$rel");
            return "pak:$p" if $IDX{lc $p};
        }
        return defined $cand ? "file:$cand" : "pak:" . norm_entity_path($rel);
    }
    my ($p) = $vp =~ /^pak:(.*)$/s;
    return 'pak:' . ($rel =~ m{^/} ? norm_entity_path($rel) : norm_entity_path(dirname($p) . "/$rel"));
}

sub find_entity {
    my ($arg) = @_;
    return "file:$arg" if -f $arg;
    load_sources();
    my $p = norm_entity_path($arg);
    return "pak:$p" if $IDX{lc $p};
    die "not in the paks: $arg\n" if $p =~ m{/};
    my $n = lc $p;
    $n =~ s/\.(def|mdl)$//;
    my @hit = sort { ($a =~ /\.mdl$/) <=> ($b =~ /\.mdl$/) || length($a) <=> length($b) }
              grep { m{(?:^|/)\Q$n\E\.(?:def|mdl)$} } keys %IDX;
    die "entity '$arg' not found (looking for $n.def / $n.mdl)\n" unless @hit;
    my %dir;
    my @dirs = grep { !$dir{ dirname($_) }++ } @hit;
    if (@dirs > 1) { warn "note: '$arg' is in several places, taking the first:\n" . join('', map { "   $_\n" } @dirs[0 .. ($#dirs > 5 ? 5 : $#dirs)]) }
    my $h = $IDX{ $hit[0] };
    return 'pak:' . ($h->[0]{type} eq 'zip' ? $h->[1] : $hit[0]);
}

# ------------------------------------------------------------------ SDL (.mdl/.def/.mtl)
# node = [name, atoms and child nodes...]; ( ... ) is a node too
sub sdl {
    my ($txt) = @_;
    my @stack = (['']);
    while ($txt =~ /\G(?:\s+|;[^\n]*|([{}()])|"((?:[^"\\]|\\.)*)"|([^\s{}()";]+))/gc) {
        if (defined $1) {
            if ($1 eq '{' || $1 eq '(') { my $n = []; push @{ $stack[-1] }, $n; push @stack, $n }
            elsif (@stack > 1) { my $n = pop @stack; unshift @$n, '' if !@$n || ref $n->[0] }    # [0] is always the name
        }
        elsif (defined $2) { push @{ $stack[-1] }, $2 }
        elsif (defined $3) { push @{ $stack[-1] }, $3 }
    }
    my $r = $stack[0];
    $_->[0] //= '' for grep { ref } @$r;
    return $r;
}
sub children { my ($n, $k) = @_; return grep { ref $_ && defined $_->[0] && !ref $_->[0] && lc $_->[0] eq lc $k } @$n[1 .. $#$n] }
sub child { my @d = children(@_); return $d[0] }
sub numbers {
    my ($n) = @_;
    my @r;
    for my $x (@$n[1 .. $#$n]) {
        if (ref $x) { push @r, numbers($x) }
        elsif ($x =~ /^[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?$/i) { push @r, $x + 0 }
        else { for (split ' ', $x) { push @r, $_ + 0 if /^[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?$/i } }
    }
    return @r;
}
sub string_of { my ($n) = @_; return undef unless $n; for (@$n[1 .. $#$n]) { return $_ unless ref } return undef }
sub find_node {    # the first node with this name anywhere in the tree
    my ($n, $k) = @_;
    for my $c (grep { ref } @$n[1 .. $#$n]) {
        return $c if !ref $c->[0] && lc $c->[0] eq lc $k;
        my $r = find_node($c, $k);
        return $r if $r;
    }
    return undef;
}

# ------------------------------------------------------------------ matrices: [R(3 rows), t]
sub ident { return [[[1, 0, 0], [0, 1, 0], [0, 0, 1]], [0, 0, 0]] }
sub mm3 {
    my ($a, $b) = @_;
    my @r;
    for my $i (0 .. 2) { for my $j (0 .. 2) { $r[$i][$j] = $a->[$i][0] * $b->[0][$j] + $a->[$i][1] * $b->[1][$j] + $a->[$i][2] * $b->[2][$j] } }
    return \@r;
}
sub vm3 { my ($v, $m) = @_; return [map { $v->[0] * $m->[0][$_] + $v->[1] * $m->[1][$_] + $v->[2] * $m->[2][$_] } 0 .. 2] }
sub compose {    # first $l (local), then $p (parent)
    my ($l, $p) = @_;
    my $t = vm3($l->[1], $p->[0]);
    return [mm3($l->[0], $p->[0]), [map { $t->[$_] + $p->[1][$_] } 0 .. 2]];
}
sub inverse {    # [R, t] -> [R^-1, -t*R^-1]
    my ($m) = @_;
    my $a = $m->[0];
    my @c = ([$a->[1][1] * $a->[2][2] - $a->[1][2] * $a->[2][1], $a->[0][2] * $a->[2][1] - $a->[0][1] * $a->[2][2], $a->[0][1] * $a->[1][2] - $a->[0][2] * $a->[1][1]],
             [$a->[1][2] * $a->[2][0] - $a->[1][0] * $a->[2][2], $a->[0][0] * $a->[2][2] - $a->[0][2] * $a->[2][0], $a->[0][2] * $a->[1][0] - $a->[0][0] * $a->[1][2]],
             [$a->[1][0] * $a->[2][1] - $a->[1][1] * $a->[2][0], $a->[0][1] * $a->[2][0] - $a->[0][0] * $a->[2][1], $a->[0][0] * $a->[1][1] - $a->[0][1] * $a->[1][0]]);
    my $det = $a->[0][0] * $c[0][0] + $a->[0][1] * $c[1][0] + $a->[0][2] * $c[2][0] || 1;
    my $ri = [map { my $r = $_; [map { $_ / $det } @$r] } @c];
    my $t = vm3($m->[1], $ri);
    return [$ri, [map { -$_ } @$t]];
}
sub tp { my ($m, $v) = @_; my $r = vm3($v, $m->[0]); return [map { $r->[$_] + $m->[1][$_] } 0 .. 2] }
sub node_transform {
    my ($n) = @_;
    my $m = ident();
    for my $c (grep { ref } @$n[1 .. $#$n]) {
        next if ref $c->[0];
        my $k = lc $c->[0];
        my @v = numbers($c);
        if ($k eq 'orientation' && @v >= 9)  { $m->[0] = [[@v[0 .. 2]], [@v[3 .. 5]], [@v[6 .. 8]]] }
        elsif ($k eq 'position' && @v >= 3)  { $m->[1] = [@v[0 .. 2]] }
        elsif ($k eq 'matrix34' && @v >= 12) { $m = [[[@v[0 .. 2]], [@v[3 .. 5]], [@v[6 .. 8]]], [@v[9 .. 11]]] }
    }
    return $m;
}

# ------------------------------------------------------------------ EPLY
# EPLY | BNDS 6f | [SKIN] | MESH* (u32 flags, u32 first triangle, u32 triangle count, u32 x,
# [u32 colour when x&0x200], u8 len + .mtl name, [with SKIN: u8 n + n bone indices]) |
# VERT (u32 count, u16 stride, u16 flags, data: 3f position, 3f normal, 2f uv, ...) | INDX (u32 count, u16 indices)
my %PLY;
sub read_ply {
    my ($vp) = @_;
    return $PLY{$vp} if exists $PLY{$vp};
    my $d = read_vp($vp);
    unless (defined $d) { warn "missing file $vp\n"; return $PLY{$vp} = undef }
    unless (substr($d, 0, 4) eq 'EPLY') { warn "$vp: not an EPLY mesh\n"; return $PLY{$vp} = undef }
    my %m = (vp => $vp, mesh => [], v => [], i => []);
    my $p = 4;
    my $L = length $d;
    while ($p + 4 <= $L) {
        my $tag = substr($d, $p, 4);
        $p += 4;
        if ($tag eq 'BNDS') { $m{bnds} = [unpack 'f<6', substr($d, $p, 24)]; $p += 24 }
        elsif ($tag eq 'SKIN') {    # u32 bone count, (u8 len + name)*; vertex: 3f position, weights, indices...
            my $n = unpack 'V', substr($d, $p, 4);
            $p += 4;
            $m{skin} = [];    # also with n = 0: MESH still has a bone list
            for (1 .. $n) { my $l = ord substr($d, $p, 1); push @{ $m{skin} }, substr($d, $p + 1, $l); $p += 1 + $l }
        }
        elsif ($tag eq 'MESH') {
            my ($fl, $ff, $fc, $x) = unpack 'V4', substr($d, $p, 16);
            $p += 16;
            $p += 4 if $x & 0x200;
            my $l = ord substr($d, $p, 1);
            my $nm = substr($d, $p + 1, $l);
            unless ($nm =~ /^[\x20-\x7e]+$/) {    # unknown layout - look for a .mtl name nearby
                my $q = substr($d, $p - 4, 48);
                if ($q =~ /([\x01-\x40])([\x20-\x7e]+?\.mtl)/ && ord($1) == length $2) { $nm = $2; $p = $p - 4 + $-[0]; $l = length $nm }
                else { warn "$vp: cannot parse a MESH block (flags $fl/$x)\n"; last }
            }
            $p += 1 + $l;
            $p += 1 + ord substr($d, $p, 1) if $m{skin};    # with SKIN: u8 count + the mesh's bone indices
            push @{ $m{mesh} }, { flags => $fl, x => $x, ff => $ff, fc => $fc, mtl => $nm };
        }
        elsif ($tag eq 'VERT') {
            my ($n, $s, $fl) = unpack 'Vvv', substr($d, $p, 8);
            $p += 8;
            my @v;
            for my $k (0 .. $n - 1) { push @v, unpack 'f<3', substr($d, $p + $k * $s, 12) }
            $m{v} = \@v;
            $m{stride} = $s;
            $m{vflags} = $fl;
            $p += $n * $s;
        }
        elsif ($tag eq 'INDX') {
            my $n = unpack 'V', substr($d, $p, 4);
            $p += 4;
            $m{i} = [unpack "v$n", substr($d, $p, 2 * $n)];
            $p += 2 * $n;
        }
        else {    # after INDX there can be MROR, ADJA, a second EPLY glued on - the geometry is already there
            $m{unknown} = $tag;
            warn "$vp: unknown block '$tag' (skipping the rest)\n" unless @{ $m{i} };
            last;
        }
    }
    $m{mesh} = [{ ff => 0, fc => int(@{ $m{i} } / 3), mtl => '' }] unless @{ $m{mesh} };
    return $PLY{$vp} = \%m;
}

my %MTL;
sub material {
    my ($plyvp, $mtl) = @_;
    my $vp = beside($plyvp, $mtl);
    return $MTL{$vp} //= do {
        my $t = read_vp($vp);
        my %r = (name => $mtl, diffuse => '', blend => 'none');
        if (defined $t) {
            my $s = sdl($t);
            my $mat = child($s, 'material') || $s;
            $r{diffuse} = string_of(child($mat, 'diffuse')) // '';
            $r{blend} = lc(string_of(child($mat, 'blend')) // 'none');
        }
        \%r;
    };
}

# a colour from the texture/material name
sub material_colour {
    my ($m) = @_;
    my $s = lc "$m->{diffuse} $m->{name}";
    return [96, 120, 62]  if $s =~ /net|camo|maskir/;
    return [176, 156, 112] if $s =~ /sandbag|bag|mesh_bag/;
    return [150, 106, 66] if $s =~ /log|wood|plank|board|bark|timber|beam|derev|brus/;
    return [152, 152, 146] if $s =~ /concrete|beton|stone|brick|cement/;
    return [118, 124, 132] if $s =~ /metal|steel|iron|wire/;
    return [138, 116, 80] if $s =~ /land|ground|earth|ridge|dirt|soil|sand|mud|trench|clay|grass/;
    my $h = 0;
    $h = ($h * 31 + ord) % 360 for split //, $s;
    return hsv($h, 0.35, 0.75);
}
sub hsv {
    my ($h, $s, $v) = @_;
    my $c = $v * $s;
    my $x = $c * (1 - abs((($h / 60) % 2) + ($h / 60 - int($h / 60)) - 1));
    my @r = $h < 60 ? ($c, $x, 0) : $h < 120 ? ($x, $c, 0) : $h < 180 ? (0, $c, $x) : $h < 240 ? (0, $x, $c) : $h < 300 ? ($x, 0, $c) : ($c, 0, $x);
    return [map { int(255 * ($_ + $v - $c)) } @r];
}

# ------------------------------------------------------------------ model (.def/.mdl)
my %MODEL;
sub load_model {
    my ($vp) = @_;
    return $MODEL{$vp} if $MODEL{$vp};
    my %M = (vp => $vp, bones => [], obstacles => [], areas => [], volumes => []);
    if ($vp =~ /\.ply$/i) {
        push @{ $M{bones} }, { name => basename($vp, '.ply'), W => ident(), meshes => [{ vp => $vp, file => basename($vp) }] };
        return $MODEL{$vp} = \%M;
    }
    my $txt = read_vp($vp) // die "cannot read $vp\n";
    my $mdlvp = $vp;
    if ($vp =~ /\.def$/i) {
        $M{def} = $vp;
        # the .def + its (include "...") from a pak or disk (e.g. lafette.inc with {extension}); /properties/... skipped
        my @trees;
        my %seen;
        my $include;
        $include = sub {
            my ($fvp, $t, $depth) = @_;
            return if $seen{$fvp}++ || $depth > 4;
            my $s = sdl($t);
            push @trees, $s;
            my @st = ($s);
            while (my $n = shift @st) {
                for my $c (grep { ref } @$n[1 .. $#$n]) {
                    if (!ref $c->[0] && lc $c->[0] eq 'include' && defined(my $f = string_of($c))) {
                        my $ivp = beside($fvp, $f);
                        my $it = read_vp($ivp);
                        $include->($ivp, $it, $depth + 1) if defined $it;
                    } else { push @st, $c }
                }
            }
        };
        $include->($vp, $txt, 0);
        my ($ext) = grep { defined } map { string_of(find_node($_, 'extension')) } @trees;
        if (!$ext) { (my $m = $vp) =~ s/\.def$/.mdl/i; $ext = basename($m) }
        # {placer {place "1" {entity "X"} {linkbone "attach1"} {handlebone "body"}}} - entity X on a bone
        if (my ($pl) = grep { defined } map { find_node($_, 'placer') } @trees) {
            for my $p (children($pl, 'place')) {
                my $e = string_of(child($p, 'entity')) // next;
                push @{ $M{placer} }, { name => string_of($p) // '', entity => $e,
                    link => string_of(child($p, 'linkbone')) // '', handle => string_of(child($p, 'handlebone')) // '' };
            }
        }
        $mdlvp = beside($vp, $ext);
        $txt = read_vp($mdlvp) // die "def $vp points to $ext, but $mdlvp does not exist\n";
    }
    $M{mdl} = $mdlvp;
    my $s = sdl($txt);
    my %bw;
    if (my $sk = child($s, 'skeleton')) {
        my $rec;
        $rec = sub {
            my ($n, $W, $parent) = @_;
            my $L = node_transform($n);
            my $Wk = compose($L, $W);
            my %k = (name => string_of($n) // '?', W => $Wk, parent => $parent, meshes => []);
            my $par = string_of(child($n, 'parameters'));
            $k{param} = $par if defined $par;
            my $vis = child($n, 'visibility');
            $k{hidden} = 1 if $vis && (numbers($vis))[0] == 0;
            my @vv = children($n, 'volumeview');
            for my $lod (children($n, 'lodview')) { my @w = children($lod, 'volumeview'); push @vv, $w[0] if @w }
            for my $v (@vv) {
                my $f = string_of($v) // next;
                push @{ $k{meshes} }, { vp => beside($mdlvp, $f), file => $f, ground => child($v, 'ground') ? 1 : 0 };
            }
            push @{ $M{bones} }, \%k;
            $bw{ lc $k{name} } = $Wk;
            $rec->($_, $Wk, $k{name}) for children($n, 'bone');
        };
        $rec->($_, ident(), undef) for children($sk, 'bone');
    }
    for my $k (qw(obstacle area)) {
        for my $n (children($s, $k)) {
            my $shape = shape2($n) or next;
            my @t = children($n, 'tags');
            my $tags = join ' ', grep { !ref } map { @$_[1 .. $#$_] } @t;
            push @{ $M{ $k eq 'obstacle' ? 'obstacles' : 'areas' } }, { name => string_of($n) // '', shape => $shape, tags => $tags };
        }
    }
    for my $n (children($s, 'volume')) {
        my $bn = string_of(child($n, 'bone')) // '';
        my $W = $bw{ lc $bn } // ident();
        my $L = node_transform($n);
        my %b = (name => string_of($n) // '', bone => $bn, W => compose($L, $W));
        if (my $box = child($n, 'box')) { $b{box} = [numbers($box)] }
        elsif (my $ph = child($n, 'polyhedron')) { $b{poly} = string_of($ph) }
        elsif (my $c = child($n, 'cylinder')) { $b{cyl} = [numbers($c)] }
        push @{ $M{volumes} }, \%b;
    }
    return $MODEL{$vp} = \%M;
}

# obb2 / polygon2 / circle2 -> a list of 2D points in entity space
sub shape2 {
    my ($n) = @_;
    if (my $o = child($n, 'obb2')) {
        my @c = numbers(child($o, 'center') || ['', 0, 0]);
        my @e = numbers(child($o, 'extent') || ['', 0, 0]);
        my @a = numbers(child($o, 'axis') || ['', 1, 0]);
        my $l = sqrt($a[0] ** 2 + $a[1] ** 2) || 1;
        my @u = ($a[0] / $l, $a[1] / $l);
        my @v = (-$u[1], $u[0]);
        return { type => 'obb2', c => \@c, e => \@e, a => \@u,
                 pts => [map { [$c[0] + $_->[0] * $e[0] * $u[0] + $_->[1] * $e[1] * $v[0], $c[1] + $_->[0] * $e[0] * $u[1] + $_->[1] * $e[1] * $v[1]] } ([-1, -1], [1, -1], [1, 1], [-1, 1])] };
    }
    if (my $p = child($n, 'polygon2')) {
        my @v = numbers($p);
        my @pk;
        push @pk, [splice(@v, 0, 2)] while @v >= 2;
        return { type => 'polygon2', pts => \@pk };
    }
    if (my $c = child($n, 'circle2')) {
        my @c = numbers(child($c, 'center') || ['', 0, 0]);
        my ($r) = numbers(child($c, 'radius') || ['', 1]);
        return { type => 'circle2', c => \@c, r => $r, pts => [map { [$c[0] + $r * cos($_ * 3.14159265 / 12), $c[1] + $r * sin($_ * 3.14159265 / 12)] } 0 .. 23] };
    }
    return undef;
}

# ------------------------------------------------------------------ scene
# instance: {model, W, name, nr, options}
my @INST;
my $TITLE;

sub instance_transform {
    my (%a) = @_;
    my $ang = ($a{rot} // 0) * 3.14159265358979 / 180;
    my @s = ref $a{scale} ? @{ $a{scale} } : (($a{scale} // 1) x 3);
    my ($c, $s) = (cos $ang, sin $ang);
    my $R = [[$c * $s[0], $s * $s[0], 0], [-$s * $s[1], $c * $s[1], 0], [0, 0, $s[2]]];
    return [$R, [$a{x} // 0, $a{y} // 0, $a{z} // 0]];
}

# Polish keywords of the assembly format (before 0.1.0) -> English
my %ASM_KEY = (tytul => 'title', siatka => 'grid', kosci => 'bones', bryly => 'volumes', przeszkody => 'obstacles',
               szer => 'width', elewacja => 'elevation', przekroj => 'section', bez => 'hide',
               obr => 'rot', skala => 'scale', na => 'on', kotwica => 'anchor', nazwa => 'name');

sub load_assembly {
    my ($file) = @_;
    open my $fh, '<:encoding(UTF-8)', $file or die "cannot open $file: $!\n";
    my $nr = 0;
    while (my $w = <$fh>) {
        $w =~ s/\s+#.*$//;
        $w =~ s/^\s*#.*$//;
        $w =~ s/^\s+|\s+$//g;
        next unless length $w;
        my ($k, $rest) = split ' ', $w, 2;
        my $dk = $ASM_KEY{ lc $k } // lc $k;
        if ($dk eq 'title') { $TITLE = $rest; next }
        if ($dk =~ /^(grid|bones|volumes|obstacles|width|elevation|section)$/) { $O{$dk} //= $rest; next }
        if ($dk eq 'hide') { push @hide, $rest; next }
        my %a;
        my @pos;
        for my $t (split ' ', $rest // '') {
            if ($t =~ /^(\w+)=(.*)$/) { $a{ $ASM_KEY{ lc $1 } // lc $1 } = $2 } else { push @pos, $t }
        }
        @a{qw(x y z rot scale)} = map { $a{$_} // shift(@pos) } qw(x y z rot scale);
        $a{scale} = [split /,/, $a{scale}] if defined $a{scale} && $a{scale} =~ /,/;
        $a{scale} = $a{s} if !defined $a{scale} && defined $a{s};
        $nr++;
        my $vp = find_entity($k);
        my $M = load_model($vp);
        my $W = instance_transform(%a);
        my $pa;
        if (defined(my $kt = $a{anchor})) {    # the point of the entity that must land on (x, y, z)
            if ($kt =~ /^[-\d.,e+]+$/i) { my @v = split /,/, $kt; $pa = [$v[0] // 0, $v[1] // 0, $v[2] // 0] }
            elsif (my ($ob) = grep { lc $_->{name} eq lc $kt } @{ $M->{obstacles} }, @{ $M->{areas} }) {
                my @p = @{ $ob->{shape}{pts} };
                $pa = [(sum0(map { $_->[0] } @p) / @p), (sum0(map { $_->[1] } @p) / @p), 0];
            }
            elsif (my ($kb) = grep { lc $_->{name} eq lc $kt } @{ $M->{bones} }) { $pa = $kb->{W}[1] }
            else { die "$file: anchor=$kt - no such obstacle/area/bone in $k\n" }
            my $o = vm3($pa, $W->[0]);
            $W->[1] = [map { $W->[1][$_] - $o->[$_] } 0 .. 2];
        }
        if (my $on = $a{on}) {
            my ($i, $bone) = $on =~ /^(\d+):(.+)$/ or die "$file: on=$on - expected nr:bone\n";
            my $base = $INST[$i - 1] or die "$file: on=$on - there is no instance $i\n";
            my ($b) = grep { lc $_->{name} eq lc $bone } @{ $base->{model}{bones} };
            die "$file: instance $i has no bone '$bone'\n" unless $b;
            $W = compose($W, compose($b->{W}, $base->{W}));
        }
        push @INST, { model => $M, W => $W, nr => $nr, arg => $k, name => $a{name} // $k, a => \%a, anchor => $pa };
    }
    die "$file: no entities\n" unless @INST;
}

# ------------------------------------------------------------------ font (atlas from ffmpeg + a TTF)
my %FONT;
sub cache_dir {
    my $d = -d '/tmp' ? '/tmp/goh-preview' : "$ENV{TEMP}/goh-preview";
    mkdir $d unless -d $d;
    return $d;
}
sub font_file {
    my $cfg = GOH::Config::get('font');
    return undef if defined $cfg && lc $cfg eq 'none';      # font: none = no labels, no ffmpeg
    my @c = ($cfg,
             '/c/Windows/Fonts/consola.ttf', 'C:/Windows/Fonts/consola.ttf',
             '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf', '/usr/share/fonts/TTF/DejaVuSansMono.ttf',
             '/usr/share/fonts/dejavu/DejaVuSansMono.ttf');
    for (grep { defined } @c) { return $_ if -f $_ }
    return undef;
}
my $NO_FONT;
sub font {
    my ($S) = @_;
    return $FONT{$S} if $FONT{$S};
    return undef if $NO_FONT;
    my @glyphs = ((map { chr } 33 .. 126), split //, 'ąćęłńóśźżĄĆĘŁŃÓŚŹŻ°×→←↑↓·±…');
    my $cw = int(0.55 * $S + 0.6);
    my $ch = int($S * 1.3) + 1;
    my $base = int($S * 1.0);
    my $cols = 16;
    my $rows = ceil(@glyphs / $cols);
    my ($W, $H) = ($cols * $cw, $rows * $ch);
    my $dir = cache_dir();
    my $raw = "$dir/font$S.raw";
    unless (-s $raw && -s $raw == $W * $H) {
        my $ttf = font_file();
        my $ok = $ttf && system('ffmpeg -version >' . ($^O eq 'MSWin32' ? 'NUL' : '/dev/null') . ' 2>&1') == 0;
        unless ($ok) {
            my $why = $ttf ? 'ffmpeg not found'
                    : lc(GOH::Config::get('font') // '') eq 'none' ? 'font: none'
                    : 'no TTF font - set GOH_FONT';
            warn "note: no text labels ($why)\n";
            $NO_FONT = 1;
            return undef;
        }
        unless (-f "$dir/font.ttf" && -s "$dir/font.ttf" == -s $ttf) {
            open my $i, '<:raw', $ttf or die "$ttf: $!";
            open my $o, '>:raw', "$dir/font.ttf" or die "$dir/font.ttf: $!";
            local $/;
            print {$o} readline($i);
            close $o;
        }
        my @f;
        for my $k (0 .. $#glyphs) {
            open my $o, '>:encoding(UTF-8)', "$dir/g$k.txt" or die;
            print $o $glyphs[$k];
            close $o;
            my ($x, $y) = (($k % $cols) * $cw, int($k / $cols) * $ch + $base);
            push @f, "drawtext=fontfile=font.ttf:textfile=g$k.txt:expansion=none:fontsize=$S:fontcolor=white:x=$x:y=$y-ascent";
        }
        open my $o, '>', "$dir/vf$S.txt" or die;
        print $o join(',', @f);
        close $o;
        require Cwd;
        my $old = Cwd::getcwd();
        chdir $dir or die "$dir: $!";
        my $rc = system('ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "color=black:s=${W}x$H", '-frames:v', '1',
                        '-/vf', "vf$S.txt", '-f', 'rawvideo', '-pix_fmt', 'gray', "font$S.raw");
        chdir $old;
        if ($rc != 0) { warn "note: ffmpeg could not build the font atlas - no text labels\n"; $NO_FONT = 1; return undef }
    }
    open my $fh, '<:raw', $raw or die "$raw: $!";
    local $/;
    my $d = <$fh>;
    my %g;
    for my $k (0 .. $#glyphs) {
        my ($x0, $y0) = (($k % $cols) * $cw, int($k / $cols) * $ch);
        $g{ $glyphs[$k] } = [map { [unpack 'C*', substr($d, ($y0 + $_) * $W + $x0, $cw)] } 0 .. $ch - 1];
    }
    return $FONT{$S} = { cw => $cw, ch => $ch, g => \%g };
}
sub char_width { my $F = font($_[0] // 14); return $F ? $F->{cw} : int(0.55 * ($_[0] // 14) + 0.6) }

# ------------------------------------------------------------------ image (array of 0xRRGGBB)
sub new_image { my ($w, $h, $col) = @_; return { w => $w, h => $h, p => [($col) x ($w * $h)] } }
sub blend {
    my ($c, $k, $a) = @_;
    my ($r, $g, $b) = (($c >> 16) & 255, ($c >> 8) & 255, $c & 255);
    return (int($r + ($k->[0] - $r) * $a) << 16) | (int($g + ($k->[1] - $g) * $a) << 8) | int($b + ($k->[2] - $b) * $a);
}
sub text {
    my ($img, $x, $y, $s, $col, %o) = @_;    # x,y = top left corner
    my $F = font($o{size} // 14) or return length($s) * char_width($o{size});
    my ($cw, $ch) = @$F{qw(cw ch)};
    my $halo = $o{halo} // [255, 255, 255];
    my @chars = split //, $s;
    my $p = $img->{p};
    my ($W, $H) = @$img{qw(w h)};
    for my $phase ($o{no_halo} ? (1) : (0, 1)) {
        my $cx = $x;
        for my $z (@chars) {
            my $g = $F->{g}{$z};
            if ($g) {
                for my $gy (0 .. $ch - 1) {
                    my $row = $g->[$gy];
                    for my $gx (0 .. $cw - 1) {
                        my $a = $row->[$gx] or next;
                        if ($phase == 0) {
                            for my $d ([-1, 0], [1, 0], [0, -1], [0, 1], [-1, -1], [1, 1], [-1, 1], [1, -1]) {
                                my ($px, $py) = ($cx + $gx + $d->[0], $y + $gy + $d->[1]);
                                next if $px < 0 || $py < 0 || $px >= $W || $py >= $H;
                                $p->[$py * $W + $px] = blend($p->[$py * $W + $px], $halo, $a / 255 * 0.85);
                            }
                        } else {
                            my ($px, $py) = ($cx + $gx, $y + $gy);
                            next if $px < 0 || $py < 0 || $px >= $W || $py >= $H;
                            $p->[$py * $W + $px] = blend($p->[$py * $W + $px], $col, $a / 255);
                        }
                    }
                }
            }
            $cx += $cw;
        }
    }
    return length($s) * $cw;
}
sub text_width { my ($s, $r) = @_; return length($s) * char_width($r // 14) }
sub write_png_rgb {
    my ($f, $img) = @_;
    my ($w, $h, $p) = @$img{qw(w h p)};
    my $raw = '';
    for my $y (0 .. $h - 1) {
        $raw .= "\0" . pack('C*', map { (($_ >> 16) & 255, ($_ >> 8) & 255, $_ & 255) } @$p[$y * $w .. $y * $w + $w - 1]);
    }
    my $chunk = sub { my ($t, $d) = @_; return pack('N', length $d) . $t . $d . pack('N', Compress::Zlib::crc32($t . $d)) };
    open my $fh, '>:raw', $f or die "cannot write $f: $!\n";
    print $fh "\x89PNG\r\n\x1a\n", $chunk->('IHDR', pack('NNCCCCC', $w, $h, 8, 2, 0, 0, 0)),
              $chunk->('IDAT', Compress::Zlib::compress($raw, 6)), $chunk->('IEND', '');
    close $fh;
}

# ------------------------------------------------------------------ scene geometry
my (@TRI, @LIN, @MARK, $BB);   # triangles in engine space; overlay lines; bone markers
sub bb_add { my ($p) = @_; $BB //= [[@$p], [@$p]]; for (0 .. 2) { $BB->[0][$_] = $p->[$_] if $p->[$_] < $BB->[0][$_]; $BB->[1][$_] = $p->[$_] if $p->[$_] > $BB->[1][$_] } }

my @NOTES;    # legend lines
sub fmt { my $v = sprintf '%.1f', $_[0]; $v =~ s/\.0$//; $v = '0' if $v eq '-0'; return $v }
sub fmtp { return '(' . join(' ', map { fmt($_) } @{ $_[0] }) . ')' }

sub expand_placers {    # entities from {placer}: the handlebone of entity X put on the linkbone
    my @new;
    for my $in (@INST) {
        for my $p (@{ $in->{model}{placer} // [] }) {
            my ($lk) = grep { lc $_->{name} eq lc $p->{link} } @{ $in->{model}{bones} };
            my $vp = eval { find_entity($p->{entity}) };
            unless ($lk && $vp) { push @NOTES, "placer \"$p->{name}\": $p->{entity} on $p->{link} - " . ($vp ? 'no such bone' : 'no such entity') . ', not drawn'; next }
            my $X = load_model($vp);
            my ($hk) = grep { lc $_->{name} eq lc $p->{handle} } @{ $X->{bones} };
            my $W = compose(inverse($hk ? $hk->{W} : ident()), compose($lk->{W}, $in->{W}));
            push @new, { model => $X, W => $W, nr => "$in->{nr}p", name => $p->{entity}, child => 1,
                         a => { bones => $O{bones} // ($p->{handle} ? quotemeta($p->{handle}) : 0), obstacles => 0, volumes => 0 } };
            push @NOTES, sprintf('placer "%s": %s, bone %s on %s of instance #%s -> entity origin %s%s', $p->{name}, $p->{entity},
                $p->{handle} || '-', $p->{link}, $in->{nr}, fmtp($W->[1]), $hk ? '' : ' (no handlebone, handle = origin)');
        }
    }
    push @INST, @new;
}

sub build_scene {
    expand_placers() unless $O{no_placer};
    my $single = (grep { !$_->{child} } @INST) == 1;
    my $id = 0;
    my %ply_noted;
    for my $in (@INST) {
        my $M = $in->{model};
        my $o = $in->{a} // {};
        my $pk = $o->{bones} // $O{bones} // ($single ? 1 : 0);
        my $pb = $o->{volumes} // $O{volumes} // ($single ? 1 : 0);
        my $pp = $o->{obstacles} // $O{obstacles} // 1;
        my @hidei = (@hide, defined $o->{hide} ? $o->{hide} : ());
        my $pref = $in->{child} ? "$in->{name}: " : $single ? '' : "#$in->{nr} ";
        unless ($single || $in->{child}) {
            my $a = $in->{a};
            push @NOTES, sprintf('#%d %s  pos %s rot %s scale %s%s  [%s]', $in->{nr}, $in->{name}, fmtp($in->{W}[1]),
                fmt($a->{rot} // 0), ref $a->{scale} ? join(',', @{ $a->{scale} }) : fmt($a->{scale} // 1),
                $a->{on} ? " on $a->{on}" : '', $M->{def} ? basename($M->{def}) : basename($M->{mdl} // $M->{vp}));
        }
        for my $k (@{ $M->{bones} }) {
            my $W = compose($k->{W}, $in->{W});
            for my $s (@{ $k->{meshes} }) {
                next if grep { $s->{file} =~ /$_/i || $k->{name} =~ /$_/i } @hidei;
                my $ply = read_ply($s->{vp}) or next;
                my $v = $ply->{v};
                my @wv;
                for (my $j = 0; $j < @$v; $j += 3) {
                    my $p = tp($W, [$v->[$j], $v->[$j + 1], $v->[$j + 2]]);
                    push @wv, $p;
                    bb_add($p) unless $k->{hidden};
                }
                $id++;
                for my $ms (@{ $ply->{mesh} }) {
                    my $mat = material($s->{vp}, $ms->{mtl});
                    my $col = material_colour($mat);
                    my $alpha = $k->{hidden} ? 0.30 : $mat->{blend} eq 'test' ? 0.55 : $mat->{blend} eq 'blend' ? 0.75 : 1;
                    my $idx = $ply->{i};
                    for my $t ($ms->{ff} .. $ms->{ff} + $ms->{fc} - 1) {
                        my @p = map { $wv[ $idx->[3 * $t + $_] // 0 ] } 0 .. 2;
                        next if grep { !defined } @p;
                        push @TRI, [@p, $col, $alpha, $id];
                    }
                }
                unless ($in->{child} || $ply_noted{ $s->{vp} }++) {
                    my $b = $ply->{bnds};
                    push @NOTES, sprintf('%s%s (bone %s%s): BNDS x %s..%s y %s..%s z %s..%s, %d tris, %s', $pref, $s->{file}, $k->{name},
                        ($k->{hidden} ? ', visibility 0' : '') . ($s->{ground} ? ', {Ground}' : ''), map({ fmt($_) } @$b[0, 3, 1, 4, 2, 5]),
                        int(@{ $ply->{i} } / 3), join('+', map { $_->{mtl} . (material($s->{vp}, $_->{mtl})->{blend} ne 'none' ? '(' . material($s->{vp}, $_->{mtl})->{blend} . ')' : '') } @{ $ply->{mesh} })) if $b;
                }
            }
            if ($pk && ($pk =~ /^[01]$/ || $k->{name} =~ /$pk/i)) {
                my $pos = $W->[1];
                push @MARK, { p => $pos, name => $pref . $k->{name}, W => $W, empty => !@{ $k->{meshes} } };
                bb_add($pos);
                push @NOTES, sprintf('%sbone %s%s: %s%s', $pref, $k->{name}, $k->{parent} ? " (in $k->{parent})" : '', fmtp($pos),
                    defined $k->{param} ? "  \"$k->{param}\"" : '') if $single || !@{ $k->{meshes} };
            }
        }
        if ($pp) {
            for my $group (['obstacles', [200, 30, 30], 0], ['areas', [30, 70, 200], 1]) {
                my ($kl, $col, $dashed) = @$group;
                for my $ob (@{ $M->{$kl} }) {
                    my @pk = map { tp($in->{W}, [$_->[0], $_->[1], 0]) } @{ $ob->{shape}{pts} };
                    for my $j (0 .. $#pk) { push @LIN, { a => $pk[$j], b => $pk[ ($j + 1) % @pk ], col => $col, w => 2, dashed => $dashed, type => 'ob' } }
                    bb_add($_) for @pk;
                    my $ks = $ob->{shape};
                    push @NOTES, sprintf('%s%s "%s": %s%s', $pref, $kl eq 'obstacles' ? 'obstacle' : 'area', $ob->{name},
                        $ks->{type} eq 'obb2' ? sprintf('centre %s half-size %s axis %s', fmtp($ks->{c}), fmtp($ks->{e}), fmtp($ks->{a}))
                        : $ks->{type} eq 'circle2' ? sprintf('circle %s r %s', fmtp($ks->{c}), fmt($ks->{r})) : scalar(@{ $ks->{pts} }) . ' pts',
                        $ob->{tags} ? "  [$ob->{tags}]" : '') if $single;
                }
            }
        }
        if ($pb) {
            for my $b (@{ $M->{volumes} }) {
                my $W = compose($b->{W}, $in->{W});
                if ($b->{box}) {
                    my ($sx, $sy, $sz) = map { $_ / 2 } @{ $b->{box} };
                    my @r = map { my $c = $_; tp($W, [($c & 1 ? 1 : -1) * $sx, ($c & 2 ? 1 : -1) * $sy, ($c & 4 ? 1 : -1) * $sz]) } 0 .. 7;
                    for my $e ([0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]) {
                        push @LIN, { a => $r[ $e->[0] ], b => $r[ $e->[1] ], col => [230, 130, 0], w => 1, alpha => 0.8, type => 'volume' };
                    }
                }
                push @NOTES, sprintf('%svolume "%s" (bone %s): %s%s', $pref, $b->{name}, $b->{bone} || '-', fmtp($W->[1]),
                    $b->{box} ? ' box ' . join('x', map { fmt($_) } @{ $b->{box} }) : $b->{poly} ? " polyhedron $b->{poly} (not drawn)" : '') if $single;
            }
        }
    }
    die "nothing to draw\n" unless $BB;
}

# ------------------------------------------------------------------ projection and rasterization
# Render space = (x, -y, z): right-handed, so the image is not a mirror.
sub norm3 { my ($v) = @_; my $l = sqrt($v->[0] ** 2 + $v->[1] ** 2 + $v->[2] ** 2) || 1; return [map { $_ / $l } @$v] }
sub camera {
    my ($type, $az, $el) = @_;
    return { r => [1, 0, 0], u => [0, 1, 0], f => [0, 0, -1] } if $type eq 'top';
    if ($type eq 'front') {    # $az = the viewer's side in engine space: +y -y +x -x
        my %f = ('+y' => [0, 1, 0], '-y' => [0, -1, 0], '+x' => [-1, 0, 0], '-x' => [1, 0, 0]);
        my $f = $f{$az} or die "--elevation: +y, -y, +x or -x\n";
        return { r => [$f->[1], -$f->[0], 0], u => [0, 0, 1], f => $f };
    }
    my ($a, $e) = map { $_ * 3.14159265358979 / 180 } ($az, $el);
    my $d = [cos($e) * cos($a), cos($e) * sin($a), sin($e)];    # from the target to the viewer (render space)
    my $f = [map { -$_ } @$d];
    my $r = norm3([$f->[1], -$f->[0], 0]);
    my $u = [$r->[1] * $f->[2] - $r->[2] * $f->[1], $r->[2] * $f->[0] - $r->[0] * $f->[2], $r->[0] * $f->[1] - $r->[1] * $f->[0]];
    return { r => $r, u => $u, f => $f };
}
sub project {    # engine point -> (x, y, depth) in world units
    my ($k, $p) = @_;
    my @q = ($p->[0], -$p->[1], $p->[2]);
    return ($q[0] * $k->{r}[0] + $q[1] * $k->{r}[1] + $q[2] * $k->{r}[2],
            $q[0] * $k->{u}[0] + $q[1] * $k->{u}[1] + $q[2] * $k->{u}[2],
            $q[0] * $k->{f}[0] + $q[1] * $k->{f}[1] + $q[2] * $k->{f}[2]);
}

sub grid_step {
    my ($range) = @_;
    return $O{grid} if $O{grid};
    my $s = $range / 12;
    my $p = 10 ** floor(log($s) / log(10));
    for my $m (1, 2, 2.5, 5, 10) { return $m * $p if $m * $p >= $s }
}

sub draw_panel {
    my ($P) = @_;    # {type, az, el, w, h, scale (optional), title}
    my $ss = $O{ss};
    my $K = camera($P->{type}, $P->{az} // 0, $P->{el} // 0);
    my ($W, $H) = ($P->{w} * $ss, $P->{h} * $ss);
    my ($ml, $mr, $mt, $mb) = $P->{type} =~ /top|front/ ? (48, 14, 26, 26) : (14, 14, 26, 14);
    # extent in the projection
    my @c = map { [$BB->[$_ & 1][0], $BB->[($_ >> 1) & 1][1], $BB->[($_ >> 2) & 1][2]] } 0 .. 7;
    my ($x0, $x1, $y0, $y1) = (1e30, -1e30, 1e30, -1e30);
    my $step = $P->{step};
    if ($P->{type} !~ /top|front/) {    # the grid at z=0 must fit too
        push @c, map { [$_->[0], $_->[1], 0] } @c;
    }
    for (@c) { my ($x, $y) = project($K, $_); $x0 = $x if $x < $x0; $x1 = $x if $x > $x1; $y0 = $y if $y < $y0; $y1 = $y if $y > $y1 }
    my $sk = $P->{scale} // do { my $a = ($P->{w} - $ml - $mr) / (($x1 - $x0) || 1); my $b = ($P->{h} - $mt - $mb) / (($y1 - $y0) || 1); $a < $b ? $a : $b };
    $P->{scale_used} = $sk;
    my $S = $sk * $ss;
    my $ox = ($ml + ($P->{w} - $ml - $mr - ($x1 - $x0) * $sk) / 2) * $ss - $x0 * $S;
    my $oy = ($mt + ($P->{h} - $mt - $mb - ($y1 - $y0) * $sk) / 2) * $ss + $y1 * $S;
    my $proj = sub { my ($x, $y, $d) = project($K, $_[0]); return ($x * $S + $ox, $oy - $y * $S, $d) };
    $P->{proj} = sub { my ($x, $y, $d) = $proj->($_[0]); return ($x / $ss, $y / $ss, $d) };

    my $N = $W * $H;
    my @col = (0xEEF0F3) x $N;
    my @dep = (1e30) x $N;
    my @id = (0) x $N;
    my $L = norm3([-0.35, 0.45, 0.82]);    # light in render space
    my ($zmin, $zmax) = ($BB->[0][2], $BB->[1][2]);
    my $zr = ($zmax - $zmin) || 1;

    my $raster = sub {
        my ($t, $a) = @_;
        my @s = map { [$proj->($_)] } @$t[0 .. 2];
        my ($ax, $ay, $az) = @{ $s[0] };
        my ($bx, $by, $bz) = @{ $s[1] };
        my ($cx, $cy, $cz) = @{ $s[2] };
        my $area = ($bx - $ax) * ($cy - $ay) - ($cx - $ax) * ($by - $ay);
        return if abs($area) < 1e-12;
        # flat shading from the normal in render space
        my @q = map { [$_->[0], -$_->[1], $_->[2]] } @$t[0 .. 2];
        my @u = map { $q[1][$_] - $q[0][$_] } 0 .. 2;
        my @v = map { $q[2][$_] - $q[0][$_] } 0 .. 2;
        my $n = norm3([$u[1] * $v[2] - $u[2] * $v[1], $u[2] * $v[0] - $u[0] * $v[2], $u[0] * $v[1] - $u[1] * $v[0]]);
        my $sw = abs($n->[0] * $L->[0] + $n->[1] * $L->[1] + $n->[2] * $L->[2]);
        my $lum = 0.42 + 0.58 * $sw;
        if ($P->{type} eq 'top') { my $zs = ($t->[0][2] + $t->[1][2] + $t->[2][2]) / 3; $lum *= 0.70 + 0.30 * ($zs - $zmin) / $zr }
        my $k = $t->[3];
        my $pc = ((int(($k->[0] * $lum) > 255 ? 255 : $k->[0] * $lum)) << 16) | ((int(($k->[1] * $lum) > 255 ? 255 : $k->[1] * $lum)) << 8) | int(($k->[2] * $lum) > 255 ? 255 : $k->[2] * $lum);
        my @pk = ([$k->[0] * $lum, $k->[1] * $lum, $k->[2] * $lum]);
        my $dzdx = (($bz - $az) * ($cy - $ay) - ($cz - $az) * ($by - $ay)) / $area;
        my $dzdy = (($cz - $az) * ($bx - $ax) - ($bz - $az) * ($cx - $ax)) / $area;
        my $ymin = $ay < $by ? ($ay < $cy ? $ay : $cy) : ($by < $cy ? $by : $cy);
        my $ymax = $ay > $by ? ($ay > $cy ? $ay : $cy) : ($by > $cy ? $by : $cy);
        my $ya = ceil($ymin - 0.5); $ya = 0 if $ya < 0;
        my $yb = floor($ymax - 0.5); $yb = $H - 1 if $yb > $H - 1;
        my @edges = ([$ax, $ay, $bx, $by], [$bx, $by, $cx, $cy], [$cx, $cy, $ax, $ay]);
        my $id = $t->[5];
        for my $y ($ya .. $yb) {
            my $py = $y + 0.5;
            my ($xl, $xr) = (1e30, -1e30);
            for my $e (@edges) {
                my ($x1, $y1, $x2, $y2) = @$e;
                next if ($py < $y1 && $py < $y2) || ($py > $y1 && $py > $y2) || $y1 == $y2;
                my $x = $x1 + ($py - $y1) * ($x2 - $x1) / ($y2 - $y1);
                $xl = $x if $x < $xl;
                $xr = $x if $x > $xr;
            }
            next if $xl > $xr;
            my $xa = ceil($xl - 0.5); $xa = 0 if $xa < 0;
            my $xb = floor($xr - 0.5); $xb = $W - 1 if $xb > $W - 1;
            next if $xa > $xb;
            my $z = $az + $dzdx * ($xa + 0.5 - $ax) + $dzdy * ($py - $ay);
            my $i = $y * $W + $xa;
            if ($a >= 1) {
                for my $x ($xa .. $xb) {
                    if ($z < $dep[$i]) { $dep[$i] = $z; $col[$i] = $pc; $id[$i] = $id }
                    $z += $dzdx; $i++;
                }
            } else {
                for my $x ($xa .. $xb) {
                    $col[$i] = blend($col[$i], $pk[0], $a) if $z < $dep[$i] - 0.05;
                    $z += $dzdx; $i++;
                }
            }
        }
    };
    my @tri = @TRI;
    if ($P->{type} eq 'front' && defined $O{section}) {    # cut what lies in front of the plane (viewer's side)
        my ($sign, $axis) = $P->{az} =~ /^([-+])([xy])$/;
        my $i = $axis eq 'x' ? 0 : 1;
        my $v = $O{section};
        @tri = $sign eq '+' ? grep { $_->[0][$i] <= $v || $_->[1][$i] <= $v || $_->[2][$i] <= $v } @tri
                            : grep { $_->[0][$i] >= $v || $_->[1][$i] >= $v || $_->[2][$i] >= $v } @tri;
    }
    $raster->($_, 1) for grep { $_->[4] >= 1 } @tri;

    # edges: a jump in depth or a change of object
    my $thr = (($BB->[1][0] - $BB->[0][0]) + ($BB->[1][1] - $BB->[0][1]) + ($BB->[1][2] - $BB->[0][2])) / 3 * 0.02;
    $thr = 0.8 if $thr < 0.8;
    my @edge;
    for my $y (0 .. $H - 2) {
        my $i = $y * $W;
        for my $x (0 .. $W - 2) {
            my $d = $dep[$i];
            my ($dr, $dd) = ($dep[$i + 1], $dep[$i + $W]);
            if ($d < 1e29 || $dr < 1e29 || $dd < 1e29) {
                if (abs($d - $dr) > $thr || abs($d - $dd) > $thr || $id[$i] != $id[$i + 1] || $id[$i] != $id[$i + $W]) {
                    my $j = $d <= $dr && $d <= $dd ? $i : $dr < $dd ? $i + 1 : $i + $W;
                    push @edge, $j;
                }
            }
            $i++;
        }
    }
    for my $j (@edge) { my $c = $col[$j]; $col[$j] = ((int((($c >> 16) & 255) * 0.45)) << 16) | ((int((($c >> 8) & 255) * 0.45)) << 8) | int(($c & 255) * 0.45) }

    # transparent ones: farthest first
    my @pz = sort { $b->[1] <=> $a->[1] } map { my $t = $_; [$t, ((project($K, $t->[0]))[2] + (project($K, $t->[1]))[2] + (project($K, $t->[2]))[2]) / 3] } grep { $_->[4] < 1 } @tri;
    $raster->($_->[0], $_->[0][4]) for @pz;

    # lines: stamping squares; optional depth test
    my $line = sub {
        my ($a, $b, $col, $wd, $alpha, $test, $dashed) = @_;
        my ($xa, $ya, $za) = $proj->($a);
        my ($xb, $yb, $zb) = $proj->($b);
        my $len = sqrt(($xb - $xa) ** 2 + ($yb - $ya) ** 2);
        my $n = int($len / 0.7) + 1;
        my $r = $wd * $ss / 2;
        my $r0 = floor(-$r + 0.5);
        my $r1 = $r0 + int($wd * $ss) - 1;
        $r1 = $r0 if $r1 < $r0;
        my %done;
        for my $k (0 .. $n) {
            my $f = $k / $n;
            next if $dashed && (int($f * $len / (7 * $ss)) % 2);
            my $x = int($xa + ($xb - $xa) * $f);
            my $y = int($ya + ($yb - $ya) * $f);
            my $z = $za + ($zb - $za) * $f;
            for my $dy ($r0 .. $r1) {
                my $yy = $y + $dy;
                next if $yy < 0 || $yy >= $H;
                for my $dx ($r0 .. $r1) {
                    my $xx = $x + $dx;
                    next if $xx < 0 || $xx >= $W;
                    my $i = $yy * $W + $xx;
                    next if $done{$i}++;
                    next if $test && $z > $dep[$i] + $thr * 0.5;
                    $col[$i] = blend($col[$i], $col, $alpha);
                }
            }
        }
    };

    # grid
    my $g0 = [map { floor($BB->[0][$_] / $step) * $step } 0 .. 2];
    my $g1 = [map { ceil($BB->[1][$_] / $step) * $step } 0 .. 2];
    my @labels;    # [x, y, text, alignment]
    if ($P->{type} eq 'top') {
        for (my $x = $g0->[0]; $x <= $g1->[0] + 1e-6; $x += $step) {
            my $axis = abs($x) < 1e-6;
            $line->([$x, $g0->[1], 0], [$x, $g1->[1], 0], [40, 50, 70], $axis ? 1.5 : 1, $axis ? 0.55 : 0.22, 0);
            push @labels, [$x, $g1->[1], fmt($x), 'bottom'];
        }
        for (my $y = $g0->[1]; $y <= $g1->[1] + 1e-6; $y += $step) {
            my $axis = abs($y) < 1e-6;
            $line->([$g0->[0], $y, 0], [$g1->[0], $y, 0], [40, 50, 70], $axis ? 1.5 : 1, $axis ? 0.55 : 0.22, 0);
            push @labels, [$g0->[0], $y, fmt($y), 'left'];
        }
    } elsif ($P->{type} eq 'front') {
        my $h = $P->{az} =~ /y/ ? 0 : 1;    # horizontal image axis (engine x or y)
        my $pt = sub { my ($a, $z) = @_; my @p = (0, 0, $z); $p[$h] = $a; return \@p };
        for (my $a = $g0->[$h]; $a <= $g1->[$h] + 1e-6; $a += $step) {
            $line->($pt->($a, $g0->[2]), $pt->($a, $g1->[2]), [40, 50, 70], abs($a) < 1e-6 ? 1.5 : 1, abs($a) < 1e-6 ? 0.5 : 0.2, 0);
            push @labels, [@{ $pt->($a, $g0->[2]) }[0, 1], fmt($a), 'bottomz', $g0->[2]];
        }
        my ($l, $p) = ($g0->[$h], $g1->[$h]);
        ($l, $p) = ($p, $l) if ((project($K, $pt->($p, 0)))[0] < (project($K, $pt->($l, 0)))[0]);
        for (my $z = $g0->[2]; $z <= $g1->[2] + 1e-6; $z += $step) {
            my $zero = abs($z) < 1e-6;
            $line->($pt->($g0->[$h], $z), $pt->($g1->[$h], $z), $zero ? [20, 120, 40] : [40, 50, 70], $zero ? 2 : 1, $zero ? 0.75 : 0.2, 0);
            push @labels, [@{ $pt->($l, $z) }[0, 1], fmt($z), 'leftz', $z];
        }
    } else {
        for (my $x = $g0->[0]; $x <= $g1->[0] + 1e-6; $x += $step) {
            $line->([$x, $g0->[1], 0], [$x, $g1->[1], 0], [40, 50, 70], abs($x) < 1e-6 ? 1.5 : 1, abs($x) < 1e-6 ? 0.55 : 0.25, 1);
        }
        for (my $y = $g0->[1]; $y <= $g1->[1] + 1e-6; $y += $step) {
            $line->([$g0->[0], $y, 0], [$g1->[0], $y, 0], [40, 50, 70], abs($y) < 1e-6 ? 1.5 : 1, abs($y) < 1e-6 ? 0.55 : 0.25, 1);
        }
        my $dl = $step * 2;
        $line->([0, 0, 0], [$dl, 0, 0], [210, 40, 40], 2, 0.9, 0);
        $line->([0, 0, 0], [0, $dl, 0], [30, 150, 40], 2, 0.9, 0);
        $line->([0, 0, 0], [0, 0, $dl], [40, 70, 220], 2, 0.9, 0);
        push @labels, [$dl * 1.08, 0, '+x', 'axis', 0, [210, 40, 40]], [0, $dl * 1.08, '+y', 'axis', 0, [30, 150, 40]], [0, 0, '+z', 'axis', $dl * 1.08, [40, 70, 220]];
    }

    # overlays (obstacles, volumes) - always visible
    for my $l (@LIN) {
        next if $P->{type} eq 'front' && $l->{type} eq 'ob';
        $line->($l->{a}, $l->{b}, $l->{col}, $l->{w}, $l->{alpha} // 0.9, 0, $l->{dashed});
    }
    # axes of bones without a mesh (attachment points)
    my $al = $step * 0.8;
    for my $z (grep { $_->{empty} } @MARK) {
        my $R = $z->{W}[0];
        my $p = $z->{p};
        $line->($p, [map { $p->[$_] + $R->[0][$_] * $al } 0 .. 2], [220, 40, 40], 1.5, 0.9, 0);
        $line->($p, [map { $p->[$_] + $R->[1][$_] * $al } 0 .. 2], [30, 160, 40], 1.5, 0.9, 0);
    }

    # downsampling
    my ($w, $h) = ($P->{w}, $P->{h});
    my $img = { w => $w, h => $h, p => [] };
    my $q = $ss * $ss;
    for my $y (0 .. $h - 1) {
        for my $x (0 .. $w - 1) {
            my ($r, $g, $b) = (0, 0, 0);
            for my $dy (0 .. $ss - 1) {
                my $i = ($y * $ss + $dy) * $W + $x * $ss;
                for (0 .. $ss - 1) { my $c = $col[$i++]; $r += ($c >> 16) & 255; $g += ($c >> 8) & 255; $b += $c & 255 }
            }
            $img->{p}[$y * $w + $x] = (int($r / $q) << 16) | (int($g / $q) << 8) | int($b / $q);
        }
    }
    undef @col; undef @dep; undef @id;

    # grid labels
    my $pp = $P->{proj};
    for my $e (@labels) {
        my ($wx, $wy, $t, $align, $wz, $col) = @$e;
        my ($x, $y) = $pp->([$wx, $wy, $wz // 0]);
        my $tw = text_width($t, 12);
        if ($align eq 'bottom' || $align eq 'bottomz') {
            next if $x < $ml - 4 || $x > $w - 6;
            text($img, int($x - $tw / 2), $h - $mb + 6, $t, [60, 66, 80], size => 12, no_halo => 1);
        } elsif ($align eq 'left' || $align eq 'leftz') {
            next if $y < $mt + 4 || $y > $h - $mb - 4;
            text($img, $ml - $tw - 6, int($y - 8), $t, [60, 66, 80], size => 12, no_halo => 1);
        } else { text($img, int($x - $tw / 2), int($y - 8), $t, $col, size => 14) }
    }
    # bone markers (grouped when they fall on the same screen spot)
    my @groups;
    for my $z (@MARK) {
        my ($x, $y) = $pp->($z->{p});
        my ($g) = grep { abs($_->{x} - $x) < 5 && abs($_->{y} - $y) < 5 } @groups;
        if ($g) { push @{ $g->{n} }, $z->{name} } else { push @groups, { x => $x, y => $y, n => [$z->{name}] } }
    }
    my @taken;
    for my $g (@groups) {
        my ($x, $y) = (int($g->{x} + 0.5), int($g->{y} + 0.5));
        for my $d (-3 .. 3) { for my $e (-3 .. 3) { next if abs($d) + abs($e) > 3; my ($xx, $yy) = ($x + $d, $y + $e); next if $xx < 0 || $yy < 0 || $xx >= $w || $yy >= $h; $img->{p}[$yy * $w + $xx] = abs($d) + abs($e) == 3 ? 0xFFFFFF : 0xB01890 } }
        my $t = join ', ', @{ $g->{n} };
        my $tw = text_width($t, 13);
        my ($tx, $ty) = ($x + 6, $y - 8);
        $tx = $x - 6 - $tw if $tx + $tw > $w - 2;
        my $ty0 = $ty;
        for (1 .. 8) {
            last unless grep { $tx < $_->[2] && $tx + $tw > $_->[0] && $ty < $_->[3] && $ty + 16 > $_->[1] } @taken;
            $ty += 15;
        }
        push @taken, [$tx, $ty, $tx + $tw, $ty + 16];
        if ($ty != $ty0) {    # label moved away - a leader line to the marker
            my ($lx, $ly) = ($tx < $x ? $tx + $tw : $tx - 1, $ty + 8);
            my $n = int(abs($ly - $y) + abs($lx - $x)) + 1;
            for my $k (0 .. $n) {
                my ($px, $py) = (int($x + ($lx - $x) * $k / $n), int($y + ($ly - $y) * $k / $n));
                next if $px < 0 || $py < 0 || $px >= $w || $py >= $h;
                $img->{p}[$py * $w + $px] = blend($img->{p}[$py * $w + $px], [140, 10, 110], 0.7);
            }
        }
        text($img, $tx, $ty, $t, [140, 10, 110], size => 13);
    }
    # instance numbers in the top view
    if ((grep { !$_->{child} } @INST) > 1 && $P->{type} eq 'top') {
        for my $in (grep { !$_->{child} } @INST) {
            my ($x, $y) = $pp->(tp($in->{W}, $in->{anchor} // [0, 0, 0]));
            text($img, int($x - 8), int($y - 9), "#$in->{nr}", [10, 30, 160], size => 15);
        }
    }
    # panel title and frame
    text($img, 8, 5, $P->{title}, [20, 24, 32], size => 15);
    for my $x (0 .. $w - 1) { $img->{p}[$x] = $img->{p}[($h - 1) * $w + $x] = 0xA0A6B0 }
    for my $y (0 .. $h - 1) { $img->{p}[$y * $w] = $img->{p}[$y * $w + $w - 1] = 0xA0A6B0 }
    return $img;
}

sub paste {
    my ($dst, $src, $x0, $y0) = @_;
    for my $y (0 .. $src->{h} - 1) {
        my $d = ($y0 + $y) * $dst->{w} + $x0;
        @{ $dst->{p} }[$d .. $d + $src->{w} - 1] = @{ $src->{p} }[$y * $src->{w} .. ($y + 1) * $src->{w} - 1];
    }
}

# ------------------------------------------------------------------ main
if (defined $O{find}) {
    load_sources();
    my $n = 0;
    for my $k (sort keys %IDX) { next unless $k =~ /$O{find}/i; print "$k   [", basename($IDX{$k}[0]{name}), "]\n"; last if ++$n >= 400 }
    exit 0;
}
if (defined $O{show}) {
    my $vp = find_entity($O{show});
    my $d = read_vp($vp) // die "$O{show} not found\n";
    binmode STDOUT, ':raw';
    print $d;
    exit 0;
}

if ($O{assembly}) {
    load_sources();
    load_assembly($O{assembly});
    $TITLE //= basename($O{assembly});
} else {
    unless (@args) { print STDERR $USAGE; exit 2 }
    my $vp = find_entity($args[0]);
    load_sources() if $vp =~ /^file:/;
    push @INST, { model => load_model($vp), W => ident(), nr => 1, arg => $args[0], name => $args[0], a => {} };
    $TITLE = ($vp =~ s/^\w+://r) . '  [' . source_of($vp) . ']';
}
$TITLE = $O{title} if defined $O{title};
build_scene();
my $range = (sort { $b <=> $a } map { $BB->[1][$_] - $BB->[0][$_] } 0 .. 2)[0] || 1;
my $step = grid_step($range);
unshift @NOTES, sprintf('scene bounds: x %s..%s  y %s..%s  z %s..%s  (%s x %s x %s u.)', map({ fmt($_) } $BB->[0][0], $BB->[1][0], $BB->[0][1], $BB->[1][1], $BB->[0][2], $BB->[1][2]),
    map { fmt($BB->[1][$_] - $BB->[0][$_]) } 0 .. 2);

print "$TITLE\n";
print "  $_\n" for @NOTES;
exit 0 if $O{info};

my $FW = $O{width};
my $ELEV = $O{elevation} // '+y';
$ELEV = "+$ELEV" if $ELEV =~ /^[xy]$/;
my $gap = 8;
my $pw = int(($FW - 3 * $gap) / 2);
my $ph = int($pw * 0.68);
my @panels = (
    { type => 'top', title => "top view (+x right, +y down), grid $step u." },
    { type => 'front', az => $ELEV, title => "elevation from $ELEV" . (defined $O{section} ? " (section " . ($ELEV =~ s/^[-+]//r) . "=$O{section})" : '') . ", z up, green z=0, grid $step u." },
    { type => 'iso', az => 235, el => 32, title => 'isometric from -x +y (bottom left of the top view)' },
    { type => 'iso', az => 55, el => 32, title => 'isometric from +x -y (top right of the top view)' },
);
for (@panels) { @$_{qw(w h step)} = ($pw, $ph, $step) }
# one scale for both orthographic views
{
    my $zx = $BB->[1][0] - $BB->[0][0] || 1;
    my ($zy, $zz) = (($BB->[1][1] - $BB->[0][1]) || 1, ($BB->[1][2] - $BB->[0][2]) || 1);
    my @s = (($pw - 62) / $zx, ($ph - 52) / $zy, ($ph - 52) / $zz, ($pw - 62) / ($ELEV =~ /y/ ? $zx : $zy));
    my $s = (sort { $a <=> $b } @s)[0];
    $panels[0]{scale} = $panels[1]{scale} = $s;
}

my @ld = @NOTES;
my $lh = 16;
my $ncol = @ld > 14 ? 2 : 1;
my $nrow = ceil(@ld / $ncol);
my $header = 34;
my $FH = $header + 2 * $ph + 3 * $gap + $nrow * $lh + 16;
my $img = new_image($FW, $FH, 0xFAFAFB);
text($img, 10, 7, $TITLE, [10, 14, 24], size => 18, no_halo => 1);
for my $i (0 .. 3) {
    my $p = draw_panel($panels[$i]);
    paste($img, $p, $gap + ($i % 2) * ($pw + $gap), $header + int($i / 2) * ($ph + $gap));
}
my $y0 = $header + 2 * ($ph + $gap) + 6;
my $kw = int(($FW - 20) / $ncol);
my $maxch = int($kw / char_width(13)) - 1;
for my $j (0 .. $#ld) {
    my $t = $ld[$j];
    $t = substr($t, 0, $maxch - 1) . '…' if length $t > $maxch;
    my $k = int($j / $nrow);
    text($img, 10 + $k * $kw, $y0 + ($j % $nrow) * $lh, $t, [30, 34, 44], size => 13, no_halo => 1);
}
my $out = $O{o} // do {
    require Cwd;
    my $cwd = Cwd::getcwd();
    die "give -o (the current folder is a game/mod folder: $cwd)\n" if $cwd =~ /steamapps|Gates of Hell/i;
    my $n = $O{assembly} ? basename($O{assembly}) : basename($args[0]);
    $n =~ s/\.\w+$//;
    "preview-$n.png";
};
die "refusing to write into a game/mod folder: $out\n" if $out =~ /steamapps/i;
write_png_rgb($out, $img);
printf "saved %s (%dx%d, %d triangles, %.1f s)\n", $out, $FW, $FH, scalar(@TRI), time - $T0;
