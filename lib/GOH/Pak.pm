package GOH::Pak;
# GOH::Pak - read files straight out of GEM2 .pak archives, without unzip.
#
#   use lib "$FindBin::RealBin/../lib";
#   use GOH::Pak;
#   my $text  = GOH::Pak::read_file($pak, 'set/breed/mp/ger/mid/engineer_1.set');
#   my @names = GOH::Pak::list_files($pak);
#   print "yes\n" if GOH::Pak::has_file($pak, 'entity/a.def');
#
# A .pak is a plain ZIP archive; the big game paks use ZIP64. Entry names are
# matched case-insensitively (the engine does the same) and "\" is read as "/".
# Supported methods: stored (0) and deflate (8) - the only two the game uses.
#
# Each pak is opened once and its central directory is kept in memory, so later
# reads are a seek plus an inflate. This matters: a generator that spawned
# `unzip -p` once per file (hundreds of processes, each re-reading the directory)
# starved the Windows desktop while the game was running.

use strict;
use warnings;
use Compress::Raw::Zlib ();
use Exporter 'import';

our $VERSION   = '0.1.0';
our @EXPORT_OK = qw(open_pak list_files has_file read_file);

my %OPEN;   # pak path -> { fh, e => { lc name -> [offset, packed size, size, method, name] } }

sub open_pak {
    my ($path) = @_;
    return $OPEN{$path} if $OPEN{$path};
    open my $fh, '<:raw', $path or die "cannot open $path: $!\n";
    my $size = -s $fh;
    my $tail = $size < 70000 ? $size : 70000;         # EOCD + comment + ZIP64 locator
    seek $fh, $size - $tail, 0;
    my $buf;
    read $fh, $buf, $tail;
    my $i = rindex $buf, "PK\x05\x06";
    die "$path: no ZIP central directory (not a pak?)\n" if $i < 0;
    my (undef, undef, undef, undef, $n, $cd_size, $cd_off) = unpack 'VvvvvVV', substr($buf, $i, 20);
    my $l64 = rindex $buf, "PK\x06\x07", $i;          # ZIP64: the real numbers are in EOCD64
    if ($l64 >= 0 && ($cd_off == 0xFFFFFFFF || $n == 0xFFFF || $cd_size == 0xFFFFFFFF)) {
        my $off64 = unpack 'Q<', substr($buf, $l64 + 8, 8);
        seek $fh, $off64, 0;
        my $e64;
        read $fh, $e64, 56;
        die "$path: bad ZIP64 end of central directory\n" unless substr($e64, 0, 4) eq "PK\x06\x06";
        ($n, $cd_size, $cd_off) = unpack 'Q<Q<Q<', substr($e64, 32, 24);
    }
    seek $fh, $cd_off, 0;
    my $cd;
    read $fh, $cd, $cd_size;
    my %e;
    my $p = 0;
    for (1 .. $n) {
        my @h = unpack 'VvvvvvvVVVvvvvvVV', substr($cd, $p, 46);
        last unless $h[0] == 0x02014b50;
        my ($meth, $cs, $us, $nl, $xl, $cl, $lo) = @h[4, 8, 9, 10, 11, 12, 16];
        my $name = substr($cd, $p + 46, $nl);
        if ($us == 0xFFFFFFFF || $cs == 0xFFFFFFFF || $lo == 0xFFFFFFFF) {    # ZIP64 extra field 0x0001
            my $x = substr($cd, $p + 46 + $nl, $xl);
            while (length $x >= 4) {
                my ($id, $sz) = unpack 'vv', $x;
                if ($id == 1) {
                    my @q = unpack 'Q<*', substr($x, 4, $sz);
                    $us = shift @q if $us == 0xFFFFFFFF;
                    $cs = shift @q if $cs == 0xFFFFFFFF;
                    $lo = shift @q if $lo == 0xFFFFFFFF;
                    last;
                }
                $x = substr($x, 4 + $sz);
            }
        }
        $p += 46 + $nl + $xl + $cl;
        next if $name =~ m{/$};
        $name =~ tr{\\}{/};
        $e{lc $name} = [$lo, $cs, $us, $meth, $name];
    }
    return $OPEN{$path} = { path => $path, fh => $fh, e => \%e };
}

# Every file name in the pak (original case), in no particular order.
sub list_files { my $z = open_pak($_[0]); return map { $_->[4] } values %{ $z->{e} } }

sub has_file { my ($pak, $entry) = @_; return exists open_pak($pak)->{e}{lc($entry =~ tr{\\}{/}r)} }

# Contents of one file; dies when it is not there.
sub read_file {
    my ($pak, $entry) = @_;
    my $z = open_pak($pak);
    my $e = $z->{e}{lc($entry =~ tr{\\}{/}r)} or die "$entry not found in $pak\n";
    my ($lo, $cs, $us, $meth) = @$e;
    my $fh = $z->{fh};
    seek $fh, $lo, 0;
    my $h;
    read $fh, $h, 30;
    my ($nl, $xl) = unpack 'vv', substr($h, 26, 4);
    seek $fh, $lo + 30 + $nl + $xl, 0;
    my $data = '';
    read $fh, $data, $cs if $cs;
    return $data if $meth == 0;
    die "$pak: $entry - unsupported compression method $meth\n" unless $meth == 8;
    my ($inf, $st) = Compress::Raw::Zlib::Inflate->new(-WindowBits => -Compress::Raw::Zlib::MAX_WBITS(),
                                                        -Bufsize => $us || 4096);
    my $out = '';
    $st = $inf->inflate($data, $out);
    die "$pak: $entry - inflate error $st\n" unless $st == Compress::Raw::Zlib::Z_STREAM_END() || $st == 0;
    return $out;
}

# Close every open pak (tests and long-running scripts that rewrite paks).
sub close_all { close $_->{fh} for values %OPEN; %OPEN = () }

1;
