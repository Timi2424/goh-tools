#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 Polish name) for pe/dictionary.pl.
# The Polish commands (tablice, enumy, modul) still work; note that `gen` now
# writes tables.txt / enums.txt (was tablice.txt / enumy.txt).
# Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/dictionary.pl';
do $target;
die $@ if $@;
die "cannot run $target: $!\n" unless -f $target;
exit 0;
