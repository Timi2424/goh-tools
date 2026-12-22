#!/usr/bin/perl
# script.t - GOH::Script: file checks, the GEM2 parser, name extraction, dictionary registries.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use GOH::Script;

sub problems { [ map { "$_->{level}:$_->{line}" } GOH::Script::check_text(shift) ] }
sub has { my ($p, $re) = @_; scalar grep { $_->{msg} =~ $re } GOH::Script::check_text($p) }

# ---------- check_text ----------
is_deeply(problems("{\"a\"\r\n\t{b 1}\r\n}\r\n"), [], 'a clean file has no problems');
is_deeply(problems("{\"a\"\n\t{b 1}\n"), ['error:0'], 'missing closing brace -> error');
is_deeply(problems("}\n{\n"), ['error:1'], 'close before open: error on line 1 even though totals balance');
ok(has("{\"a\" {x}\n}{\"b\" {y}}\n", qr/glued/), 'glued }{"name" line is an error');
ok(has("{\"a\"}\t{\"b\"}\n", qr/glued/), 'glued line with a tab in between (Git Bash grep missed it)');
ok(!has("; }{\"commented\"\n{\"a\"}\n", qr/glued/), 'a glued line inside a comment is ignored');
is_deeply(problems("{\"a\" {text \"{ not a block\"}}\n"), [], 'braces inside strings do not count');
is_deeply(problems("{\"a\" {text \"x ; y\"}}\n"), [], 'a semicolon inside a string is not a comment');
is_deeply(problems("{\"a\" {f t()))}}\n"), ['warning:0'], 'parentheses mismatch is only a warning');
is_deeply(problems("{\"zażółć\"}\n"), ['warning:1'], 'non-ASCII outside a comment is a warning');
is_deeply(problems("; zażółć\n{\"a\"}\n"), [], 'non-ASCII inside a comment is fine');

# ---------- strip_comments keeps line numbers ----------
my $t = "a ; one\nb \"x;y\" ; two\nc\n";
is(GOH::Script::strip_comments($t), "a \nb \"x;y\" \nc\n", 'strip_comments keeps newlines and strings');

# ---------- usages: mission scripts ----------
my $mi = <<'MI';
{triggers
	{"t1"
		{condition
			{terms
				{"1.entities" {selector {tag x}}}
				{"2.time" {time 5}}
			}
		}
		{actions
			{"fade" {time 3}}
			{## "disabled_action" {x 1}}
			{"switch"
				{"case" {condition {type entities} {selector {tag y}}} {"timer" {time 1}}}
				{"default" {"delete" {selector {tag z}}}}
			}
		}
		{trigger_on_next "t2"}
	}
}
MI
my $u = GOH::Script::usages($mi);
ok($u->{mi}, 'recognized as a mission script');
my %got = map { ("$_->{kind}:$_->{name}" => 1) } @{ $u->{uses} };
ok($got{'mi_term:entities'} && $got{'mi_term:time'}, 'condition terms are found ("1.entities", "2.time")');
ok($got{'mi_action:fade'}, 'quoted action');
ok($got{'mi_action:disabled_action'}, 'action disabled by the editor (##) is still checked');
ok($got{'mi_action:switch'} && $got{'mi_action:timer'} && $got{'mi_action:delete'}, 'actions nested in switch/case/default');
ok(!$got{'mi_action:case'} && !$got{'mi_action:default'}, 'case/default are branches, not actions');
ok($got{'mi_term:entities'}, 'condition type inside a case is a term');
ok(!grep({ /trigger_on_next/ } keys %got), 'bare properties are not actions');

# fragment without {triggers}
my $frag = GOH::Script::usages(qq({"t" {condition} {actions {"my_action"}}}\n));
ok($frag->{mi} && $frag->{uses}[0]{name} eq 'my_action', 'a trigger fragment without {triggers} is checked too');

# ---------- usages: entity scripts ----------
my $inc = <<'INC';
{"block"
	{on spawn
		{link_sound "fall" "x"}
		{delay 1.0 {crew_emit}}
		{health_damage_pierce {effects {nested_param 1}}}
	}
}
(define "macro" {on hit {spawn "x" "bone"}})
INC
my $e = GOH::Script::usages($inc);
ok($e->{ent}, 'recognized as an entity script');
my %eg = map { $_->{name} => 1 } grep { $_->{kind} eq 'entity_action' } @{ $e->{uses} };
ok($eg{link_sound} && $eg{delay} && $eg{crew_emit}, 'actions, including children of delay');
ok($eg{health_damage_pierce} && !$eg{effects} && !$eg{nested_param}, 'parameters of an action are not actions');
ok($eg{spawn}, 'actions inside a macro body (define) are found');

# ---------- line numbers ----------
my $txt = "; comment\n\n{\"b\" {on x\n  {my_action}}}\n";
my ($use) = grep { $_->{name} eq 'my_action' } @{ GOH::Script::usages($txt)->{uses} };
is(GOH::Script::line_of(GOH::Script::line_index($txt), $use->{off}), 4, 'line numbers survive comment stripping');

# ---------- dictionary registries ----------
my $tmp = tempdir(CLEANUP => 1);
open my $d, '>', "$tmp/tables.txt" or die;
print $d <<'D';
# synthetic dictionary
=== 0x01000000  eHelperCommand.cpp                 entries: 2
  fade                             Helper::eFade                          trigger    time
  timer                            Helper::eTimer                         trigger    time title
=== 0x01000100  eHelperConditionTerm.cpp           entries: 1
  entities                         Helper::eTerm_Entities                 condition  selector
=== 0x01000200  eIA_Sound.cpp                      entries: 1
  link_sound                       Interaction::eLinkSound                entity
=== 0x01000300  ?                                  entries: 1
  time                             -                                      ?
D
close $d;
my $dict = GOH::Script::load_dictionary("$tmp/tables.txt");
ok($dict && $dict->{fade}, 'load_dictionary reads entries');
my $terms = GOH::Script::names_for($dict, 'mi_term');
ok($terms->{entities}, 'a term is in the term registry');
ok(!$terms->{time}, '"time" from a foreign (Lua-like) table is NOT a term - the 1.time trap');
ok(!GOH::Script::names_for($dict, 'mi_action')->{entities}, 'a term is not an action');
ok(GOH::Script::names_for($dict, 'entity_action')->{link_sound}, 'entity action registry');
is(scalar keys %{ GOH::Script::all_names($dict) }, 4, 'all_names = union of the three registries');
ok(!defined GOH::Script::load_dictionary("$tmp/missing.txt"), 'missing dictionary -> undef');

done_testing;
