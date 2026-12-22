package GOH::Corpus;
# GOH::Corpus - the game's text files pulled out of its paks, plus an index of
# every name in them.
#
# It answers the question the dictionary from the binary cannot settle: does a
# name appear in a REAL game file, in which file type, and in which form. The
# only reliable proof that a name is allowed somewhere is an occurrence in a file
# of the same type.
#
# Shared by context.pl, check-keys.pl and preflight.pl - so the story of three
# drifting copies of the brace check does not repeat itself.
#
# WHAT COUNTS AS EVIDENCE AND WHAT DOES NOT
#   - files from the game paks and from the configured corpus mods - yes
#   - loose files matching corpus_loose (e.g. a mod's own test maps) - yes,
#     except your own lab missions (lab_prefix)
#   - ANY OTHER loose file in a mod folder - NO. That is where your own
#     overrides and copied experiments land. The file that introduced the
#     TravelAltitude crash sat exactly there - indexed, it would have
#     "confirmed" itself.
#   - comment text - NO. ";{TravelAltitude 1}" is not a use.
#
# Settings (env GOH_<KEY> or goh-tools.conf):
#   corpus_dir     cache folder                default <repo>/data/corpus
#   corpus_mods    mods whose paks are indexed  default: the "mod" key (comma list)
#   corpus_loose   loose folders inside those mods' resource/ that count as
#                  evidence (glob, comma list), e.g. map/testing_ground*
#   lab_prefix     file-name prefix of your own lab missions, never evidence

use strict;
use warnings;
use File::Find;
use File::Basename qw(dirname);
use File::Path qw(make_path remove_tree);
use Cwd qw(abs_path);
use GOH::Config;
use GOH::Script;
use GOH::Pak;

our $VERSION = '0.1.0';

our $ROOT  = GOH::Config::root();
our $CACHE = GOH::Config::norm_path(GOH::Config::get('corpus_dir', "$ROOT/data/corpus"));
$CACHE = "$ROOT/$CACHE" unless $CACHE =~ m{^(?:/|[A-Za-z]:)};
our $INDEX = "$CACHE/index.tsv";

# Only paks with text. The rest is textures, sound and video - 90 GB, zero syntax.
# Paths are relative to <game>/resource (or <mod>/resource).
our @GAME_PAKS = (
    [ gamelogic  => 'gamelogic.pak'        ],
    [ properties => 'properties.pak'       ],
    [ multi      => 'map/multi.pak'        ],
    [ single     => 'map/single.pak'       ],
    [ vehicle    => 'entity/-vehicle.pak'  ],
    [ entity     => 'entity/entity.pak'    ],
    [ inventory  => 'entity/inventory.pak' ],
    # DLCs have their own syntax: 241 text files in total.
    [ dlc1       => 'dlc1.pak'             ],
    [ dlc2       => 'dlc2.pak'             ],
    [ dlc3       => 'dlc3.pak'             ],
    [ dlc4       => 'dlc4.pak'             ],
    [ dlc5       => 'dlc5.pak'             ],
    [ dlc7       => '_dlc7.pak'            ],
);
our @MOD_PAKS = (
    [ gamelogic  => 'gamelogic.pak'       ],
    [ properties => 'properties.pak'      ],
    [ multi      => 'map/multi.pak'       ],
    [ vehicle    => 'entity/-vehicle.pak' ],
    [ entity     => 'entity/entity.pak'   ],
);
our $EXT = qr/\.(def|ext|inc|set|mi|pattern|reg)$/i;

# [label, pak path] for every pak in the corpus (missing ones included - callers check -f).
sub paks {
    my @p;
    my $game = GOH::Config::game_dir();
    if ($game) { push @p, [ "game-$_->[0]", "$game/resource/$_->[1]" ] for @GAME_PAKS }
    for my $m (corpus_mods()) {
        my ($label, $dir) = @$m;
        push @p, [ "mod-$label-$_->[0]", "$dir/resource/$_->[1]" ] for @MOD_PAKS;
    }
    @p;
}

# [label, folder] for each corpus mod.
sub corpus_mods {
    my $spec = GOH::Config::get('corpus_mods') // GOH::Config::get('mod') // '';
    my @out;
    for my $s (grep { length } split /\s*,\s*/, $spec) {
        my $dir = GOH::Config::mod_dir($s) or next;
        (my $label = $s) =~ s{.*[/\\]}{};
        $label =~ s/[^\w.-]+/_/g;
        push @out, [ $label, $dir ];
    }
    @out;
}

# ---------- tokens ----------
# Every name in a file in one of three forms:
#   k  key        {name ...}
#   b  block      {"name" ...}
#   p  parameter  a bare word inside a block: {spawn "x" "bone" random_orientation}
# Strings that do not open a block ("mp/ger/pilot") are values - skipped.
# Comments are cut first, line numbers are kept.
sub tokens {
    my $t = GOH::Script::strip_comments(shift);
    my @out;
    my ($after_brace, $ln) = (0, 1);
    while ($t =~ /\G(?:(\s+)|(\{)|(\})|"([^"\n]*)"|([^\s{}"]+)|(.))/gcs) {
        # Copy BEFORE the next match: the regex in the condition below would
        # overwrite $4 and $5 before they reach the array.
        my ($ws, $open, $close, $str, $word) = ($1, $2, $3, $4, $5);
        if    (defined $ws)    { $ln += ($ws =~ tr/\n//); next }
        elsif (defined $open)  { $after_brace = 1; next }
        elsif (defined $close) { $after_brace = 0; next }
        elsif (defined $str) {
            push @out, [ $str, 'b', $ln ] if $after_brace && $str =~ m{^[A-Za-z_][\w.\-/]*$};
        }
        elsif (defined $word) {
            push @out, [ $word, ($after_brace ? 'k' : 'p'), $ln ] if $word =~ /^[A-Za-z_][\w.]*$/;
        }
        $after_brace = 0;
    }
    @out;
}

# ---------- which files are evidence ----------
sub evidence_files {
    my @p;
    find(sub { push @p, $File::Find::name if -f && /$EXT/ }, $CACHE) if -d $CACHE;
    my $lab = GOH::Config::get('lab_prefix');
    for my $m (corpus_mods()) {
        my $res = "$m->[1]/resource";
        for my $g (grep { length } split /\s*,\s*/, GOH::Config::get('corpus_loose', '')) {
            for my $d (glob "'$res/$g'") {
                next unless -d $d;
                find(sub {
                    return unless -f && /$EXT/;
                    return if defined $lab && length $lab && /^\Q$lab\E/i;
                    push @p, $File::Find::name;
                }, $d);
            }
        }
    }
    @p;
}

# ---------- build ----------
# Incremental: a pak unchanged since the last build and already extracted is
# skipped. A full build takes a few minutes, mostly because of -vehicle.pak.
sub build {
    my %o = @_;
    my $say = $o{quiet} ? sub {} : sub { print @_ };
    $say->("building corpus in $CACHE\n");
    make_path($CACHE) unless -d $CACHE;
    my $prev = (stat "$CACHE/.built")[9] // 0;
    my $changed = 0;
    my $found = 0;

    for my $p (paks()) {
        my ($label, $pak) = @$p;
        unless (-f $pak) { $say->(sprintf "  %-28s no such pak, skipped\n", $label); next }
        $found++;
        my $dir = "$CACHE/$label";
        if (-d $dir && $prev && (stat $pak)[9] <= $prev) {
            $say->(sprintf "  %-28s unchanged\n", $label);
            next;
        }
        remove_tree($dir) if -d $dir;           # the pak changed - old files may be gone
        $changed++;

        my @names = grep { $_ =~ $EXT } GOH::Pak::list_files($pak);
        unless (@names) { $say->(sprintf "  %-28s no text files\n", $label); next }
        for my $n (@names) {
            my $data = eval { GOH::Pak::read_file($pak, $n) };
            next unless defined $data;
            my $out = "$dir/$n";
            make_path(dirname($out));
            open my $w, '>:raw', $out or next;
            print $w $data;
            close $w;
        }
        $say->(sprintf "  %-28s %d files\n", $label, scalar @names);
    }
    GOH::Pak::close_all();
    warn "no game paks found - is the game installed? (goh config)\n" unless $found;

    if ($changed || !-f $INDEX) { build_index(%o) }
    else                        { $say->("  index                        unchanged\n") }

    if (open(my $w, '>', "$CACHE/.built")) { print $w scalar(localtime), "\n"; close $w }
    $say->("done\n\n");
}

# Index: name -> extension -> k/b/p counters, file count, example.
# Without it every query scanned ~25k files (~15 s), and preflight could not
# check keys on every run.
sub build_index {
    my %o = @_;
    my @files = evidence_files();
    printf "  index                        %d files...", scalar @files unless $o{quiet};
    my %ix;
    for my $f (@files) {
        open my $h, '<:raw', $f or next;
        local $/;
        my $txt = <$h>;
        close $h;
        next unless defined $txt;
        my ($ext) = $f =~ /\.(\w+)$/;
        $ext = lc $ext;
        my %in_file;
        for my $tk (tokens($txt)) {
            my ($n, $r) = @$tk;
            my $e = $ix{$n}{$ext} //= { k => 0, b => 0, p => 0, files => 0, ex => short($f) };
            $e->{$r}++;
            $in_file{$n} = 1;
        }
        $ix{$_}{$ext}{files}++ for keys %in_file;
    }
    make_path($CACHE) unless -d $CACHE;
    open my $w, '>', "$INDEX.tmp" or die "$INDEX: $!";
    print $w "# name\text\tkey\tblock\tparam\tfiles\texample\n";
    for my $n (sort keys %ix) {
        for my $e (sort keys %{ $ix{$n} }) {
            my $x = $ix{$n}{$e};
            print $w join("\t", $n, $e, @$x{qw(k b p files ex)}), "\n";
        }
    }
    close $w;
    rename "$INDEX.tmp", $INDEX or die "rename $INDEX: $!";
    printf " %d names\n", scalar keys %ix unless $o{quiet};
}

# Loads only the given names from the index (or all, when the list is empty).
# Returns { name => { ext => {k,b,p,files,ex} } }; in list context also
# { lc name => [ [name, ext, rec], ... ] } for the same names in another case.
sub load_index {
    my %want = map { $_ => 1 } @_;
    my %want_lc;                        # lc name -> how many distinct requested spellings
    $want_lc{ lc $_ }++ for keys %want;
    my (%ix, %lc);
    # Callers often do "local $/" (whole file at once) and it leaks in here: the
    # index was then read as ONE line and every key came out as "nowhere in the
    # game". A module function must not depend on the caller's globals.
    local $/ = "\n";
    open my $h, '<', $INDEX or return;
    while (my $l = <$h>) {
        next if $l =~ /^#/;
        my $tab = index($l, "\t");
        my $n = substr($l, 0, $tab);
        my $exact = !%want || $want{$n};
        # Another spelling of this name was requested too (a file can hold both the
        # right key and a wrongly-cased one - the wrong one must come out as "case",
        # not as "missing").
        my $case  = %want && $want_lc{lc $n} && $want_lc{lc $n} > ($want{$n} ? 1 : 0);
        next unless $exact || $case;
        chomp $l;
        my (undef, $e, $k, $b, $p, $files, $ex) = split /\t/, $l;
        my $rec = { k => $k, b => $b, p => $p, files => $files, ex => $ex };
        $ix{$n}{$e} = $rec if $exact;
        push @{ $lc{lc $n} }, [ $n, $e, $rec ] if $case;
    }
    close $h;
    # Second value: the same names in another letter case. We do not know whether
    # the engine is case-sensitive in keys - so this is a hint, not proof.
    wantarray ? (\%ix, \%lc) : \%ix;
}

sub has_index { -f $INDEX }

# ---------- data file keys ----------
# The TravelAltitude class of bug: a key {name ...} in a .ext / .def that the game
# never uses as a data-file key. The dictionary cannot catch it, because the
# tables in .rdata mix the scripting API with data-file keys.
#
# .ext and .def are treated as one family: a .def includes a .ext, and the same
# {Chassis ...} block appears in both.
our %FAMILY = (ext => [qw(ext def)], def => [qw(def ext)]);

# Returns the problems for one file:
#   { line, name, level => 'missing'|'elsewhere'|'case', msg }
#   missing    - the name appears NOWHERE in the game. That is what TravelAltitude looked like.
#   elsewhere  - it is in the game, but not as a key in a file of this type
#   case       - it is a key, only in a different letter case
sub check_keys {
    my ($txt, $ext) = @_;
    my $fam = $FAMILY{lc $ext} or return;
    my @keys = grep { $_->[1] eq 'k' } tokens($txt);
    return unless @keys;
    my %names = map { $_->[0] => 1 } @keys;
    my ($ix, $lc) = load_index(keys %names);

    my (@p, %seen);
    for my $tk (@keys) {
        my ($n, undef, $ln) = @$tk;
        next if $seen{$n}++;                    # each name once, with its first line
        my $po = $ix->{$n} || {};
        next if grep { $po->{$_} && $po->{$_}{k} } @$fam;   # OK: a key in .ext/.def

        if (my $other = $lc->{lc $n}) {
            my %f = map { $_ => 1 } @$fam;
            my %as_key;
            for my $w (@$other) {
                my ($game_name, $e, $rec) = @$w;
                $as_key{$game_name} = 1 if $f{$e} && $rec->{k};
            }
            if (my @k = sort keys %as_key) {
                push @p, { line => $ln, name => $n, level => 'case',
                           msg => 'used as a key in the game only in another case: ' . join(', ', @k) };
                next;
            }
        }
        if (%$po) {
            my @where = map {
                my $x = $po->{$_};
                my @j;
                push @j, 'key' if $x->{k};
                push @j, 'block' if $x->{b};
                push @j, 'parameter' if $x->{p};
                ".$_ (" . join('/', @j) . ")";
            } sort keys %$po;
            push @p, { line => $ln, name => $n, level => 'elsewhere',
                       msg => 'not a .ext/.def key - the game only has it as: ' . join(', ', @where) };
        } else {
            push @p, { line => $ln, name => $n, level => 'missing',
                       msg => 'NOWHERE in the game files - this is what TravelAltitude looked like before the crash' };
        }
    }
    @p;
}

# Paks newer than the corpus - the corpus is a snapshot, and after a game update
# it no longer matches what the engine really loads.
sub stale_paks {
    my $when = (stat "$CACHE/.built")[9] // 0;
    map { $_->[0] } grep { -f $_->[1] && (stat $_->[1])[9] > $when } paks();
}

sub short {
    my $p = shift;
    $p =~ s{^\Q$CACHE\E/}{};
    my $g = GOH::Config::game_dir();
    $p =~ s{^\Q$g\E/resource/}{GAME:} if $g;
    for my $m (corpus_mods()) { $p =~ s{^\Q$m->[1]\E/resource/}{MOD:} }
    $p =~ s{.*/([^/]+/[^/]+)$}{$1} if length($p) > 48;
    $p;
}

1;
