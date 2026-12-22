#!/usr/bin/perl
# dictionary.pl - extract the GEM2 script syntax dictionary from the game binary.
#
#   perl pe/dictionary.pl <exe> tables            registries {name -> class} + parameters
#   perl pe/dictionary.pl <exe> enums             NULL-terminated name tables
#   perl pe/dictionary.pl <exe> module <file.cpp> strings of every function of one module
#   perl pe/dictionary.pl <exe> fn <rva> [depth]  strings of a function and its callees
#   perl pe/dictionary.pl <exe> gen <folder>      writes tables.txt and enums.txt
#
# Why separate from harness.pl: harness.pl looks at code and strings; it does not read
# pointer tables or RTTI. And the core
# insight is that the engine keeps its registries as arrays of pairs
# { const char* name, Object* (*factory)() } in .data. A name has no xref in the code,
# so "harness.pl xref <name>" will not find it - you have to look for a QWORD holding
# its address in the data sections.
#
# Chain: pair table -> factory -> LEA of the vtable -> RTTI before the vtable -> class
# name -> virtual methods -> strings in them = the parameters the class accepts.
#
# OFFSETS DO NOT CARRY OVER BETWEEN BUILDS. After a game update run it again;
# nothing is hard-coded.

use strict;
use warnings;

my ($exe, $cmd, @arg) = @ARGV;
if ($exe && $exe =~ /^(-h|--help)$/) { print usage(); exit 0 }
unless ($exe && $cmd) { print STDERR usage(); exit 2 }
# Polish command names from before 0.1.0
my %ALIAS = (tablice => 'tables', enumy => 'enums', modul => 'module');
$cmd = $ALIAS{$cmd} // $cmd;
open(my $fh, '<:raw', $exe) or die "cannot open $exe: $!\n";
my $buf = do { local $/; <$fh> };
close $fh;

# ---------- PE ----------
my $lf = unpack('V', substr($buf, 0x3c, 4));
die "not a PE file\n" unless substr($buf, $lf, 4) eq "PE\0\0";
my $nsec  = unpack('v', substr($buf, $lf + 6, 2));
my $optsz = unpack('v', substr($buf, $lf + 20, 2));
my $opt   = $lf + 24;
my $base  = unpack('Q<', substr($buf, $opt + 24, 8));
my @sec;
for my $i (0 .. $nsec - 1) {
    my $o = $opt + $optsz + $i * 40;
    my $n = substr($buf, $o, 8);
    $n =~ s/\0+$//;
    my ($vsz, $va, $rsz, $rp) = unpack('VVVV', substr($buf, $o + 8, 16));
    push @sec, { n => $n, vsz => $vsz, va => $va, rsz => $rsz, rp => $rp };
}
my ($TEXT) = grep { $_->{n} eq '.text' } @sec;
die "no .text section - not an x64 game binary?\n" unless $TEXT;

sub sec_of {
    my $r = shift;
    return undef unless defined $r;
    for (@sec) { return $_ if $r >= $_->{va} && $r < $_->{va} + $_->{vsz} }
    undef;
}
sub rva2off {
    my $r = shift;
    my $s = sec_of($r) or return undef;
    my $d = $r - $s->{va};
    return undef if $d >= $s->{rsz};
    $s->{rp} + $d;
}
sub in_text { my $r = shift; defined $r && $r >= $TEXT->{va} && $r < $TEXT->{va} + $TEXT->{vsz} }

# ---------- .pdata: function boundaries ----------
my @fn;
{
    my ($pd) = grep { $_->{n} eq '.pdata' } @sec;
    die "no .pdata section\n" unless $pd;
    for my $i (0 .. int($pd->{vsz} / 12) - 1) {
        my ($b, $e) = unpack('VV', substr($buf, $pd->{rp} + $i * 12, 8));
        push @fn, [$b, $e] if $b && $e > $b;
    }
    @fn = sort { $a->[0] <=> $b->[0] } @fn;
}
sub fn_idx {
    my $r = shift;
    my ($lo, $hi) = (0, $#fn);
    while ($lo <= $hi) {
        my $m = int(($lo + $hi) / 2);
        if    ($r <  $fn[$m][0]) { $hi = $m - 1 }
        elsif ($r >= $fn[$m][1]) { $lo = $m + 1 }
        else  { return $m }
    }
    undef;
}
# MSVC splits one function into several .pdata entries (a separate unwind for a block).
# Without gluing them the end of the body is lost - and that is usually where the
# LEA of the vtable sits.
sub fn_span {
    my ($r, $cap) = @_;
    $cap //= 0x600;
    my $i = fn_idx($r);
    return ($r, $r + 0x40) unless defined $i;
    my ($b, $e) = @{ $fn[$i] };
    while ($i + 1 <= $#fn && $fn[$i + 1][0] == $e && $e - $b < $cap) { $i++; $e = $fn[$i][1] }
    ($b, $e);
}

# ---------- strings (2 characters minimum - "op", "no", "if") ----------
my %str;
for my $s (@sec) {
    next unless $s->{n} =~ /rdata|data/;
    my $blk = substr($buf, $s->{rp}, $s->{rsz});
    while ($blk =~ /([\x20-\x7e]{2,400})\0/g) {
        my $t = $1;
        my $off = $s->{rp} + pos($blk) - length($t) - 1;
        $str{ $s->{va} + ($off - $s->{rp}) } = $t;
    }
}
sub cstr {
    my $r = shift;
    my $o = rva2off($r) // return undef;
    my $e = index($buf, "\0", $o);
    return undef if $e < 0 || $e - $o > 400;
    my $v = substr($buf, $o, $e - $o);
    $v =~ /^[\x20-\x7e]*$/ ? $v : undef;
}
sub qrva {
    my $o = rva2off(shift) // return undef;
    my $v = unpack('Q<', substr($buf, $o, 8));
    return 0 unless $v;
    ($v < $base || $v > $base + 0x4000000) ? undef : $v - $base;
}

# ---------- RIP-relative LEA ----------
# The loop bound is length-7, not length-8: a LEA is 7 bytes, so with -8 the
# instruction sitting exactly at the end of a function is lost - and small factories
# end precisely on the LEA of the vtable.
sub lea_refs {
    my ($a, $b) = @_;
    my $o = rva2off($a) // return ();
    my $code = substr($buf, $o, $b - $a);
    my @out;
    for my $i (0 .. length($code) - 7) {
        my $p = ord(substr($code, $i, 1));
        next unless $p == 0x48 || $p == 0x4c;
        next unless ord(substr($code, $i + 1, 1)) == 0x8d;
        next unless (ord(substr($code, $i + 2, 1)) & 0xc7) == 0x05;
        push @out, [$a + $i, $a + $i + 7 + unpack('l<', substr($code, $i + 3, 4))];
    }
    @out;
}
sub call_targets {
    my ($a, $b) = @_;
    my $o = rva2off($a) // return ();
    my $code = substr($buf, $o, $b - $a);
    my @out;
    for my $i (0 .. length($code) - 5) {
        next unless ord(substr($code, $i, 1)) == 0xe8;
        push @out, $a + $i + 5 + unpack('l<', substr($code, $i + 1, 4));
    }
    @out;
}

# ---------- map .text -> .cpp file ----------
my @mod;
{
    my %cpp;
    for my $r (keys %str) {
        $cpp{$r} = $1 if $str{$r} =~ m{source_work.([A-Za-z0-9_]+[.](?:cpp|h))$};
    }
    for my $h (lea_refs($TEXT->{va}, $TEXT->{va} + $TEXT->{vsz})) {
        push @mod, [$h->[0], $cpp{ $h->[1] }] if $cpp{ $h->[1] };
    }
    @mod = sort { $a->[0] <=> $b->[0] } @mod;
}
sub module_of {
    my $r = shift;
    return '?' unless @mod && defined $r;
    my ($lo, $hi) = (0, $#mod);
    while ($lo < $hi) { my $m = int(($lo + $hi + 1) / 2); if ($mod[$m][0] <= $r) { $lo = $m } else { $hi = $m - 1 } }
    my $best = $mod[$lo];
    my $next = $lo + 1 <= $#mod ? $mod[$lo + 1] : undef;
    $best = $next if $next && abs($next->[0] - $r) < abs($best->[0] - $r);
    abs($best->[0] - $r) > 0x20000 ? '?' : $best->[1];
}

# ---------- RTTI: vtable -> class name ----------
sub vt_class {
    my $vt = shift;
    my $col = qrva($vt - 8) or return undef;
    my $c = rva2off($col) // return undef;
    my ($sig, undef, undef, $td) = unpack('VVVV', substr($buf, $c, 16));
    return undef unless $sig == 1;
    my $t = rva2off($td) // return undef;
    my $e = index($buf, "\0", $t + 16);
    return undef if $e < 0;
    my $n = substr($buf, $t + 16, $e - $t - 16);
    return undef unless $n =~ s{^\.\?A[UV]}{};
    $n =~ s/\@\@\z//;
    join('::', reverse split /\@/, $n);
}
sub vt_methods {
    my $vt = shift;
    my @m;
    for my $i (0 .. 127) {
        my $r = qrva($vt + $i * 8);
        last unless $r && in_text($r);
        push @m, $r;
    }
    @m;
}

# ---------- factory -> (vtable, class) ----------
my %fac;
sub factory {
    my $f = shift;
    return @{ $fac{$f} } if $fac{$f};
    my ($fs, $fe) = fn_span($f);
    my ($vt, $cls);
    for my $h (lea_refs($fs, $fe)) {
        my $c = vt_class($h->[1]);
        next unless defined $c;
        ($vt, $cls) = ($h->[1], $c);
        last;
    }
    $fac{$f} = [$vt, $cls];
    ($vt, $cls);
}

# identifier-like strings that are not parameter names
my %NOISE = map { $_ => 1 } qw(Unpack UnpackStr Property sqrtf powf expf fabsf memcpy memset);
sub ident {
    my $v = shift;
    defined $v && $v =~ /^[A-Za-z_][A-Za-z0-9_]{1,47}$/ && !$NOISE{$v};
}

# ---------- class parameters = strings in its virtual methods ----------
# One level down the call tree, but only inside the same module - otherwise names
# leak in from functions that merely happen to be linked next to it.
sub class_params {
    my ($vt, $home) = @_;
    return () unless $vt;
    my (%seen, @out, %got);
    my @q = map { [$_, 0] } vt_methods($vt);
    while (my $e = shift @q) {
        my ($f, $d) = @$e;
        next if $seen{$f}++;
        my ($fs, $fe) = fn_span($f);
        next if $fe - $fs > 4000;
        next if $d > 0 && defined $home && module_of($fs) ne $home;
        for my $h (lea_refs($fs, $fe)) {
            my $s = cstr($h->[1]);
            push @out, $s if ident($s) && !$got{$s}++;
        }
        push @q, map { [$_, $d + 1] } grep { in_text($_) } call_targets($fs, $fe) if $d < 1;
    }
    @out;
}

# ---------- tables of { name, factory } pairs ----------
sub scan_tables {
    my @t;
    for my $s (grep { $_->{n} =~ /^[.](data|rdata)$/ } @sec) {
        my $a = $s->{va};
        my $end = $s->{va} + ($s->{rsz} < $s->{vsz} ? $s->{rsz} : $s->{vsz}) - 16;
        while ($a < $end) {
            my $q0 = qrva($a);
            my $nm = $q0 ? cstr($q0) : undef;
            my $q1 = qrva($a + 8);
            my $fp = ($q1 && in_text($q1)) ? $q1 : undef;
            if (ident($nm) && $fp) {
                my @ent;
                my $b = $a;
                while ($b < $end) {
                    my $p0 = qrva($b);
                    my $n2 = $p0 ? cstr($p0) : undef;
                    my $p1 = qrva($b + 8);
                    my $f2 = ($p1 && in_text($p1)) ? $p1 : undef;
                    last unless ident($n2) && $f2;
                    push @ent, [$n2, $f2, $b];
                    $b += 16;
                }
                # Short runs are real registries too - the linker puts enum tables and
                # single globals in between. The term "camera" stands alone. They are
                # accepted only when the factory resolves to a class with RTTI.
                my $ok = @ent >= 3;
                if (!$ok && @ent) { $ok = grep { (factory($_->[1]))[1] } @ent }
                push @t, { rva => $a, ent => \@ent } if $ok;
                $a = $b;
                next;
            }
            $a += 8;
        }
    }
    @t;
}

# ---------- NULL-terminated name tables (enums) ----------
sub scan_enums {
    my @t = @_;
    my %busy;
    for my $tb (@t) { for my $en (@{ $tb->{ent} }) { $busy{ $en->[2] } = 1; $busy{ $en->[2] + 8 } = 1 } }
    my @e;
    for my $s (grep { $_->{n} =~ /^[.](data|rdata)$/ } @sec) {
        my $a = $s->{va};
        my $end = $s->{va} + ($s->{rsz} < $s->{vsz} ? $s->{rsz} : $s->{vsz}) - 16;
        while ($a < $end) {
            if (!$busy{$a}) {
                my @run;
                my $b = $a;
                while ($b < $end && !$busy{$b}) {
                    my $q = qrva($b);
                    last unless $q;
                    my $v = cstr($q);
                    last unless defined $v && length($v) <= 48;
                    push @run, $v;
                    $b += 8;
                }
                my $term = $b < $end ? qrva($b) : undef;
                if (@run >= 2 && defined $term && $term == 0) {
                    push @e, { rva => $a, v => [@run] };
                    $a = $b + 8;
                    next;
                }
            }
            $a += 8;
        }
    }
    @e;
}

# ---------- function -> the class whose vtable contains it ----------
sub owner_map {
    my @t = @_;
    my %own;
    for my $tb (@t) {
        for my $en (@{ $tb->{ent} }) {
            my ($vt, $cls) = factory($en->[1]);
            next unless $cls;
            $own{$_} = $cls for vt_methods($vt);
        }
    }
    \%own;
}

# ---------- context: IN WHICH FILE may this name be used ----------
# The tables in .rdata mix at least four kinds of names: trigger actions, condition
# terms, entity-script actions and data-file keys. The name alone settles nothing -
# "TravelAltitude" from the airborne chassis table looked like a .ext key, and
# written into a .ext it crashed the game.
#
# The context is derived from the C++ class and the source file the string lives
# in. That NARROWS THE LIST OF CANDIDATES, it is not proof. The only proof that a
# name is allowed is an occurrence in a real file of the same type - that is what
# tools/context.pl is for.
#
# It must agree with %REGISTRIES in lib/GOH/Script.pm - the same classification
# preflight uses. A mismatch would mean the dictionary says "trigger" while the
# check treats the name as a condition term.
sub context {
    my ($module, $cls) = @_;
    $module //= '?';
    $cls //= '-';

    return 'condition' if $cls    =~ /^Helper::eTerm_/
                       || $module =~ /^eHelperConditionTerm/
                       || $module =~ /^eHelperWaypointSelector/;
    return 'trigger'   if $cls    =~ /^Helper::/
                       || $module =~ /^eHelperCommand/
                       || $module =~ /^eHelperThreadStatement/;
    return 'entity'    if $cls    =~ /^Interaction::/
                       || $module =~ /^eIA_/ || $module eq 'eIC.cpp';
    return 'order'     if $cls    =~ /^Order::/     || $module =~ /^eOrder/;
    return 'interface' if $cls    =~ /^Interface::/ || $module =~ /^eInterfaceAction/
                       || $module =~ /^ui_/         || $module =~ /^mp_/;
    return 'foreign'   if $cls    =~ /^xercesc/     || $module =~ /^e(Heap|Referenced)/;

    # Data-file keys. THE QUESTION MARK IS DELIBERATE: these modules serialize .ext
    # files, game state and the scripting API alike - the binary does not let us
    # tell them apart.
    return 'data?'     if $module =~ /^e(Chassis|HumanBreed|Actor|Entity|GameEntity|Body|Material|Scene|Human|Inventory)/
                       || $cls    =~ /^(Actor|Entity|Scene|Human|Inventory|GameControl|DDA|User)::/;
    '?';
}

# ================= commands =================
if ($cmd eq 'tables' || $cmd eq 'enums' || $cmd eq 'gen') {
    my @t = scan_tables();

    my $out_tab = '';
    if ($cmd ne 'enums') {
        for my $tb (sort { $a->{rva} <=> $b->{rva} } @t) {
            my $m = module_of($tb->{ent}[0][1]);
            $out_tab .= sprintf "\n=== 0x%08x  %-34s entries: %d\n", $tb->{rva}, $m, scalar @{ $tb->{ent} };
            for my $en (@{ $tb->{ent} }) {
                my ($vt, $cls) = factory($en->[1]);
                my @p = class_params($vt, $m);
                $out_tab .= sprintf "  %-32s %-38s %-10s %s\n",
                    $en->[0], $cls // '-', context($m, $cls), join(' ', @p);
            }
        }
        $out_tab .= sprintf "\ntables in total: %d\n", scalar @t;
    }

    my $out_en = '';
    if ($cmd ne 'tables') {
        my $own = owner_map(@t);
        my %want = map { $_->{rva} => 1 } (my @en = scan_enums(@t));
        my %by;
        for my $h (lea_refs($TEXT->{va}, $TEXT->{va} + $TEXT->{vsz})) {
            next unless $want{ $h->[1] };
            my ($fs) = fn_span($h->[0]);
            $by{ $h->[1] }{ $own->{$fs} // module_of($fs) } = 1;
        }
        for my $e (@en) {
            my @src = sort keys %{ $by{ $e->{rva} } || {} };
            my %k;
            $k{ context($_, $_) } = 1 for (@src ? @src : ('?'));
            delete $k{'?'} if keys %k > 1;
            $out_en .= sprintf "0x%08x  %-44s %-10s %s\n", $e->{rva},
                (join(',', @src) || '?'),
                join('/', sort keys %k),
                join(' ', map { "\"$_\"" } @{ $e->{v} });
        }
    }

    if    ($cmd eq 'tables') { print $out_tab }
    elsif ($cmd eq 'enums')  { print $out_en }
    else {
        my $dir = $arg[0] or die "gen needs an output folder\n";
        mkdir $dir unless -d $dir;
        open my $f1, '>', "$dir/tables.txt" or die "$dir/tables.txt: $!";
        print $f1 header(), $out_tab;
        close $f1;
        open my $f2, '>', "$dir/enums.txt" or die "$dir/enums.txt: $!";
        print $f2 header(), $out_en;
        close $f2;
        print "wrote $dir/tables.txt and $dir/enums.txt\n";
    }
}
elsif ($cmd eq 'module') {
    # A whole module, not one function. Part of the syntax lives in no table at
    # all, but in a chain of string comparisons spread over several functions of
    # one .cpp file - that is the case for selector clauses.
    my $want = $arg[0] or die "give a .cpp file name\n";
    my %seen;
    for my $f (@fn) {
        my ($b, $e) = @$f;
        next if $seen{$b}++;
        next unless module_of($b) eq $want;
        my @s = grep { ident($_) } map { cstr($_->[1]) } lea_refs($b, $e);
        printf "0x%06x (%5d B) %s\n", $b, $e - $b, join(' | ', @s) if @s;
    }
}
elsif ($cmd eq 'fn') {
    my $a0 = $arg[0] // die "give an rva\n";
    $a0 =~ s/^0x//i;
    my $depth = $arg[1] // 1;
    my %seen;
    my @q = ([hex($a0), 0]);
    while (my $e = shift @q) {
        my ($f, $d) = @$e;
        next if $seen{$f}++;
        my ($fs, $fe) = fn_span($f);
        next if $fe - $fs > 6000;
        my @s = grep { ident($_) } map { cstr($_->[1]) } lea_refs($fs, $fe);
        printf "%s0x%x (%d B) [%s] %s\n", '  ' x $d, $fs, $fe - $fs, module_of($fs), join(' | ', @s) if @s;
        push @q, map { [$_, $d + 1] } grep { in_text($_) } call_targets($fs, $fe) if $d < $depth;
    }
}
else { print STDERR usage(); exit 2 }

sub header {
    my @t = localtime;
    sprintf "# generated by pe/dictionary.pl\n# exe: %s (%d B)\n# date: %04d-%02d-%02d\n"
          . "# OFFSETS ARE VALID FOR THIS BUILD ONLY - regenerate after a game update\n",
          $exe, (-s $exe), $t[5] + 1900, $t[4] + 1, $t[3];
}

sub usage {
<<"END";
dictionary.pl - the GEM2 script syntax dictionary, extracted from the game binary

  perl pe/dictionary.pl <exe> tables             registries {name -> class} + parameters
  perl pe/dictionary.pl <exe> enums              NULL-terminated name tables
  perl pe/dictionary.pl <exe> module <file.cpp>  strings of every function of a module
  perl pe/dictionary.pl <exe> fn <rva> [depth]   strings of a function and its callees
  perl pe/dictionary.pl <exe> gen <folder>       write tables.txt and enums.txt

<exe> is binaries/x64/call_to_arms.exe of your game install.
Usual call: perl pe/dictionary.pl "<game>/binaries/x64/call_to_arms.exe" gen data/dictionary
END
}
