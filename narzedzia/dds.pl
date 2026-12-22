#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 Polish folder name) for tools/dds.pl.
# Works both ways the old file did: as a command (perl narzedzia/dds.pl info x.dds)
# and as a library (local @ARGV = ('info'); do '.../narzedzia/dds.pl').
# Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/../tools/dds.pl';
do $target;
die $@ if $@;
exit dds_main() unless caller;
1;
