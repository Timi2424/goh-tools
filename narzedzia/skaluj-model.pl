#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 Polish name) for tools/scale-model.pl.
# $0 is left alone on purpose: the .mdl header comment then still says
# "skaluj-model.pl", so files rebuilt by existing scripts stay byte-identical.
# Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/../tools/scale-model.pl';
do $target;
die $@ if $@;
die "cannot run $target: $!\n" unless -f $target;
exit 0;
