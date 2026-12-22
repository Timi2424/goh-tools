#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 name) for pe/harness.pl - same arguments.
# Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/harness.pl';
do $target;
die $@ if $@;
die "cannot run $target: $!\n" unless -f $target;
exit 0;
