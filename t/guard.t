#!/usr/bin/perl
# guard.t - hooks/guard.pl (and its pre-0.1.0 alias hooks/straznik.pl) on synthetic hook input.
#
#   prove t/guard.t
#
# Hook input is built with encode_json: JSON glued together in a shell lost
# backslashes and produced invalid input, which the guard (on purpose) ignores.

use strict;
use warnings;
use Test::More;
use JSON::PP;
use IPC::Open3;
use FindBin;
use File::Temp qw(tempdir);

my @HOOKS = ("$FindBin::Bin/../hooks/guard.pl");
push @HOOKS, "$FindBin::Bin/../hooks/straznik.pl" if -f "$FindBin::Bin/../hooks/straznik.pl";

# Default protected paths (Steam default location) - independent of the machine.
my $MW = 'C:\\Program Files (x86)\\Steam\\steamapps\\workshop\\content\\400750\\1234567890\\resource';
my $MB = '/c/Program Files (x86)/Steam/steamapps/workshop/content/400750/1234567890/resource';
my $GB = '/c/Program Files (x86)/Steam/steamapps/common/Call to Arms - Gates of Hell';
my $GW = 'C:\\Program Files (x86)\\Steam\\steamapps\\common\\Call to Arms - Gates of Hell';

my $tmp = tempdir(CLEANUP => 1);
sub conf_file {
    my ($name, $text) = @_;
    my $f = "$tmp/$name";
    open my $c, '>', $f or die "$f: $!";
    print $c $text;
    close $c;
    $f;
}
my $conf_en = conf_file('guard.conf', <<'K');
# test project config
protect: D:/project/deployed/
allow: deploy.sh
log: guard.log
hint: Deploy with: bash deploy.sh
K
my $conf_pl = conf_file('straznik.conf', <<'K');
# pre-0.1.0 Polish keys
chronione: D:/projekt/wdrozone/
dozwolone: wdroz.sh
log: straznik.log
podpowiedz: Wdrazaj: bash wdroz.sh
K

sub bash { { tool_name => 'Bash', tool_input => { command => shift } } }
my @cases = (
    # [expected exit code, name, input, config]
    [2, 'Write into a mod (Windows path)', { tool_name => 'Write', tool_input => { file_path => "$MW\\set\\x.set" } }],
    [2, 'Edit in the game',                { tool_name => 'Edit',  tool_input => { file_path => "$GW\\resource\\a.bak" } }],
    [2, 'NotebookEdit in the game',        { tool_name => 'NotebookEdit', tool_input => { notebook_path => "$GW\\x.ipynb" } }],
    [0, "Write to the game's .claude",     { tool_name => 'Write', tool_input => { file_path => "$GW\\.claude\\settings.local.json" } }],
    [0, 'Edit outside the game',           { tool_name => 'Edit',  tool_input => { file_path => 'C:\\Users\\X\\repo\\SPEC.md' } }],
    [0, 'Read from a mod',                 { tool_name => 'Read',  tool_input => { file_path => "$MW\\set\\x.set" } }],
    [2, 'cp into a mod',                   bash("M=\"$MB\"; cp a.def \"\$M/entity/a.def\"")],
    [0, 'cmp against a mod',               bash("cmp \"$MB/x\" y")],
    [0, 'unzip -p, output elsewhere',      bash("unzip -p \"$MB/map/multi.pak\" a | grep b > /tmp/x")],
    [2, 'redirect into the game',          bash("echo x > \"$GB/resource/a.bak\"")],
    [0, 'ls the game',                     bash("ls -la \"$GB/\"")],
    [2, 'PowerShell Copy-Item',            { tool_name => 'PowerShell', tool_input => { command => "Copy-Item a.def \"$MW\\a.def\"" } }],
    [2, 'perl -i inside a mod',            bash("perl -pi -e s/a/b/ \"$MB/x.set\"")],
    [0, 'escape hatch # guard:',           bash("rm \"$MB/x\" # guard: test")],
    [0, 'escape hatch # straznik: (old)',  bash("rm \"$MB/x\" # straznik: test")],
    [2, "someone else's mod (all of 400750)", bash('cp a "/c/Program Files (x86)/Steam/steamapps/workshop/content/400750/123/resource/a"')],
    [0, 'not JSON at all',                 \'not json'],
    # with a project config
    [0, 'conf: allowed script',            bash("bash deploy.sh \"$MB\" && cp x \"$MB/y\""), $conf_en],
    [2, 'conf: extra protected path',      bash('cp a "D:/project/deployed/a"'), $conf_en],
    [0, 'conf: escape hatch -> project log', bash("rm \"$MB/x\" # guard: test conf"), $conf_en],
    [0, 'conf (Polish keys): allowed',     bash("bash wdroz.sh \"$MB\" && cp x \"$MB/y\""), $conf_pl],
    [2, 'conf (Polish keys): protected',   bash('cp a "D:/projekt/wdrozone/a"'), $conf_pl],
    [0, 'conf (Polish keys): escape hatch', bash("rm \"$MB/x\" # straznik: test pl"), $conf_pl],
);

# Without a config the escape-hatch log goes to ~/.claude - here, to a temp dir.
local $ENV{HOME} = $tmp;
local $ENV{USERPROFILE} = $tmp;
local $ENV{GOH_TOOLS_CONFIG} = "$tmp/none.conf";
mkdir "$tmp/.claude";

sub run_hook {
    my ($hook, $in, $conf) = @_;
    my $pid = open3(my $wr, my $rd, undef, $^X, $hook, ($conf ? $conf : ()));
    print $wr (ref $in eq 'SCALAR' ? $$in : encode_json($in));
    close $wr;
    my $out = do { local $/; <$rd> } // '';
    waitpid $pid, 0;
    return ($? >> 8, $out);
}

for my $hook (@HOOKS) {
    (my $hn = $hook) =~ s{.*/}{};
    for my $c (@cases) {
        my ($want, $name, $in, $conf) = @$c;
        my ($code, $out) = run_hook($hook, $in, $conf);
        is($code, $want, "$hn: $name") or diag $out;
    }
    my (undef, $msg) = run_hook($hook, bash('cp a "D:/project/deployed/a"'), $conf_en);
    like($msg, qr/Deploy with: bash deploy\.sh/, "$hn: hint is shown on block");
}
ok(-s "$tmp/guard.log",    'project log written (English config)');
ok(-s "$tmp/straznik.log", 'project log written (Polish config)');
ok(-s "$tmp/.claude/goh-guard.log", 'default log location used without config');

done_testing;
