#!/usr/bin/perl
# pak.t - GOH::Pak and tools/mkpak.pl on synthetic archives: stored, deflate and ZIP64.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Compress::Raw::Zlib;
use GOH::Pak;

my $tmp = tempdir(CLEANUP => 1);

sub put {
    my ($path, $data) = @_;
    (my $dir = $path) =~ s{/[^/]+$}{};
    make_path($dir);
    open my $w, '>:raw', $path or die "$path: $!";
    print $w $data;
    close $w;
}

# ---------- mkpak.pl round trip (stored, bytes untouched) ----------
my $src = "$tmp/src";
my %files = (
    'set/units/a.set'               => "{\"a\"\r\n\t{x 1}\r\n}\r\n",       # CRLF must survive
    'entity/-vehicle/tank/b.def'    => "{game_entity\n\t{Skeleton}\n}\n",
    'U.S. - [USN]/odd name.inc'     => "bracket and space in the path",
    'empty.txt'                     => '',
);
put("$src/$_", $files{$_}) for keys %files;
my $pak = "$tmp/out.pak";
my $out = `"$^X" "$FindBin::Bin/../tools/mkpak.pl" "$src" "$pak" 2>&1`;
is($? >> 8, 0, 'mkpak.pl exits 0') or diag $out;
like($out, qr/4 files/, 'mkpak.pl reports the file count');

my %listed = map { $_ => 1 } GOH::Pak::list_files($pak);
is_deeply([sort keys %listed], [sort keys %files], 'list_files returns every entry');
for my $f (sort keys %files) {
    is(GOH::Pak::read_file($pak, $f), $files{$f}, "read_file: $f byte for byte");
}
ok(GOH::Pak::has_file($pak, 'SET/UNITS/A.SET'), 'names are case-insensitive');
ok(GOH::Pak::has_file($pak, 'set\\units\\a.set'), 'backslashes are accepted');
ok(!GOH::Pak::has_file($pak, 'nope.set'), 'has_file is false for a missing entry');
eval { GOH::Pak::read_file($pak, 'nope.set') };
like($@, qr/not found/, 'read_file dies for a missing entry');

# ---------- deflate (method 8), written by hand ----------
sub zip {
    my (%o) = @_;              # entries => [[name, data, deflate?]], zip64 => 0/1
    my ($body, $cd, $n) = ('', '', 0);
    for my $e (@{ $o{entries} }) {
        my ($name, $data, $deflate) = @$e;
        my $packed = $data;
        if ($deflate) {
            my ($d) = Compress::Raw::Zlib::Deflate->new(-WindowBits => -MAX_WBITS, -AppendOutput => 1);
            $packed = '';
            $d->deflate($data, $packed);
            $d->flush($packed);
        }
        my $crc = Compress::Raw::Zlib::crc32($data);
        my $meth = $deflate ? 8 : 0;
        my $off = length $body;
        $body .= pack('VvvvvvVVVvv', 0x04034b50, 20, 0, $meth, 0, 0, $crc, length $packed, length $data, length $name, 0)
               . $name . $packed;
        if ($o{zip64}) {
            my $extra = pack('vv', 1, 24) . pack('Q<Q<Q<', length $data, length $packed, $off);
            $cd .= pack('VvvvvvvVVVvvvvvVV', 0x02014b50, 45, 45, 0, $meth, 0, 0, $crc,
                        0xFFFFFFFF, 0xFFFFFFFF, length $name, length $extra, 0, 0, 0, 0, 0xFFFFFFFF) . $name . $extra;
        } else {
            $cd .= pack('VvvvvvvVVVvvvvvVV', 0x02014b50, 20, 20, 0, $meth, 0, 0, $crc,
                        length $packed, length $data, length $name, 0, 0, 0, 0, 0, $off) . $name;
        }
        $n++;
    }
    my $cd_off = length $body;
    my $z = $body . $cd;
    if ($o{zip64}) {
        my $eocd64_off = length $z;
        $z .= pack('VQ<vvVVQ<Q<Q<Q<', 0x06064b50, 44, 45, 45, 0, 0, $n, $n, length $cd, $cd_off);
        $z .= pack('VVQ<V', 0x07064b50, 0, $eocd64_off, 1);
        $z .= pack('VvvvvVVv', 0x06054b50, 0, 0, 0xFFFF, 0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0);
    } else {
        $z .= pack('VvvvvVVv', 0x06054b50, 0, 0, $n, $n, length $cd, $cd_off, 0);
    }
    $z;
}

my $text = join '', map { "{line $_ \"some repeated text to compress\"}\r\n" } 1 .. 200;
put("$tmp/deflate.pak", zip(entries => [['gamelogic/x.inc', $text, 1], ['raw.txt', 'abc', 0], ['dir/', '', 0]]));
is(GOH::Pak::read_file("$tmp/deflate.pak", 'gamelogic/x.inc'), $text, 'deflate entry is inflated');
is(GOH::Pak::read_file("$tmp/deflate.pak", 'raw.txt'), 'abc', 'stored entry next to a deflated one');
ok(!grep({ m{/$} } GOH::Pak::list_files("$tmp/deflate.pak")), 'directory entries are skipped');

put("$tmp/zip64.pak", zip(zip64 => 1, entries => [['big/a.set', $text, 1], ['big/b.set', 'second', 0]]));
is(GOH::Pak::read_file("$tmp/zip64.pak", 'big/a.set'), $text, 'ZIP64: deflated entry');
is(GOH::Pak::read_file("$tmp/zip64.pak", 'big/b.set'), 'second', 'ZIP64: stored entry (offset from the extra field)');
is(scalar(GOH::Pak::list_files("$tmp/zip64.pak")), 2, 'ZIP64: entry count from EOCD64');

put("$tmp/not.pak", "this is not a zip file at all");
eval { GOH::Pak::open_pak("$tmp/not.pak") };
like($@, qr/no ZIP central directory/, 'a non-zip file gives a clear error');

# ---------- the pre-0.1.0 Pak.pm alias ----------
{
    local @INC = ("$FindBin::Bin/../narzedzia", @INC);
    require Pak;
    is(Pak::czytaj($pak, 'empty.txt'), '', 'legacy Pak::czytaj works');
    ok(Pak::jest($pak, 'set/units/a.set'), 'legacy Pak::jest works');
    is(scalar(Pak::lista($pak)), 4, 'legacy Pak::lista works');
}

GOH::Pak::close_all();
done_testing;
