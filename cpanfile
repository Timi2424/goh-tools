# goh-tools needs nothing outside the Perl core (5.14 or newer).
# Every module below ships with perl itself - including the perl that comes with
# Git for Windows and Strawberry Perl - and is listed so that `cpanm --installdeps .`
# and dependency scanners have something to read.

requires 'perl', '5.014';

requires 'Compress::Raw::Zlib';   # GOH::Pak - inflate pak entries
requires 'Compress::Zlib';        # dds.pl, preview.pl - PNG
requires 'JSON::PP';              # hooks/guard.pl - hook input
requires 'File::Path';
requires 'File::Temp';
requires 'File::Find';
requires 'List::Util';
requires 'Time::HiRes';
requires 'POSIX';

on 'test' => sub {
    requires 'Test::More';
    requires 'IPC::Open3';
};

# Optional, not Perl:
#   ffmpeg + a monospace TTF font   text labels in tools/preview.pl (renders without them otherwise)
#   nvidia-smi                      GPU columns in tools/perf/record.ps1
