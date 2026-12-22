package Pak;
# DEPRECATED alias (pre-0.1.0 Polish name). The module is now lib/GOH/Pak.pm (GOH::Pak).
# Kept so existing scripts with `use lib '<goh-tools>/narzedzia'; use Pak;` keep working.
# Old name -> new name: czytaj -> read_file, lista -> list_files, jest -> has_file,
# otworz -> open_pak. Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use lib dirname(abs_path(__FILE__)) . '/../lib';
use GOH::Pak ();

*otworz = \&GOH::Pak::open_pak;
*lista  = \&GOH::Pak::list_files;
*jest   = \&GOH::Pak::has_file;
*czytaj = \&GOH::Pak::read_file;

1;
