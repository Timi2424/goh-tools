#!/usr/bin/perl
# DEPRECATED alias (pre-0.1.0 Polish name) for hooks/guard.pl.
# Kept because existing .claude/settings.json files run this path as a PreToolUse
# hook. Same arguments, same exit codes; Polish config keys are still accepted.
# Will be removed in 0.2.0 - point your hook at hooks/guard.pl.
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
my $target = dirname(abs_path(__FILE__)) . '/guard.pl';
$0 = $target;
do $target;
die $@ if $@;
die "cannot run $target: $!\n" unless -f $target;
exit 0;
