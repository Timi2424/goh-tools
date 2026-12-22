#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 Polish name) for tools/snapshot-upstream.pl.
# Kept so existing scripts and hooks that call this path keep working; same
# arguments (the old Polish option/command names are still accepted).
# Will be removed in 0.2.0.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/../tools/snapshot-upstream.pl';
do $target;
die $@ if $@;
die "cannot run $target: $!\n" unless -f $target;
exit 0;
