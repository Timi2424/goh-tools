#!/usr/bin/perl
# config.t - GOH::Config: Steam library detection, env and config-file overrides.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use GOH::Config;

my $tmp = tempdir(CLEANUP => 1);
sub put { my ($f, $t) = @_; (my $d = $f) =~ s{/[^/]+$}{}; make_path($d); open my $w, '>', $f or die "$f: $!"; print $w $t; close $w }

# A fake Steam: the root library has no game; a second library (listed in
# libraryfolders.vdf, with escaped backslashes like the real file) has it under a
# custom install folder named in appmanifest_400750.acf.
my $steam = "$tmp/Steam";
my $lib2  = "$tmp/SteamLibrary";
make_path("$steam/steamapps", "$lib2/steamapps/common/GoH Custom/resource", "$lib2/steamapps/workshop/content/400750/123");
(my $lib2_vdf = $lib2) =~ s{/}{\\\\}g;
put("$steam/steamapps/libraryfolders.vdf", <<"V");
"libraryfolders"
{
	"0"
	{
		"path"		"$steam"
	}
	"1"
	{
		"path"		"$lib2_vdf"
		"apps"
		{
			"400750"		"1"
		}
	}
}
V
put("$lib2/steamapps/appmanifest_400750.acf", qq("AppState"\n{\n\t"appid"\t\t"400750"\n\t"installdir"\t\t"GoH Custom"\n}\n));

local $ENV{GOH_TOOLS_CONFIG} = "$tmp/none.conf";
local $ENV{GOH_STEAM_DIR}    = $steam;
delete local $ENV{$_} for qw(GOH_GAME_DIR GOH_WORKSHOP_DIR GOH_USER_DIR GOH_MOD GOH_GRA);
GOH::Config::reset();

my @libs = GOH::Config::steam_libraries();
ok(scalar(grep { $_ eq GOH::Config::norm_path($lib2) } @libs), 'second library read from libraryfolders.vdf');
is(GOH::Config::game_dir(), GOH::Config::norm_path("$lib2/steamapps/common/GoH Custom"), 'game found via appmanifest installdir');
is(GOH::Config::workshop_dir(), GOH::Config::norm_path("$lib2/steamapps/workshop/content/400750"), 'workshop next to the game');
is(GOH::Config::mod_dir('123'), GOH::Config::norm_path("$lib2/steamapps/workshop/content/400750/123"), 'mod_dir: Workshop id');
is(GOH::Config::mod_dir("$tmp/x"), GOH::Config::norm_path("$tmp/x"), 'mod_dir: a path is kept');
ok(!defined GOH::Config::mod_dir(), 'mod_dir: nothing configured -> undef');
{
    local $ENV{GOH_MOD} = '123';
    is(GOH::Config::mod_dir(undef), GOH::Config::norm_path("$lib2/steamapps/workshop/content/400750/123"),
       'mod_dir(undef) - an option that was not given - falls back to the configured mod');
}

# env beats detection
{
    local $ENV{GOH_GAME_DIR} = 'D:\\Games\\GoH\\';
    is(GOH::Config::game_dir(), 'D:/Games/GoH', 'GOH_GAME_DIR wins, normalized');
}
{
    local $ENV{GOH_GRA} = 'E:/old/name';
    is(GOH::Config::game_dir(), 'E:/old/name', 'pre-0.1.0 GOH_GRA still works');
}

# config file
put("$tmp/my.conf", "# comment\ngame_dir: F:/From/Conf\nmod = 999\n lab_dir : \"C:/quoted path\" \n\n");
{
    local $ENV{GOH_TOOLS_CONFIG} = "$tmp/my.conf";
    GOH::Config::reset();
    is(GOH::Config::config_file(), "$tmp/my.conf", 'GOH_TOOLS_CONFIG picks the file');
    is(GOH::Config::game_dir(), 'F:/From/Conf', 'game_dir from the config file');
    is(GOH::Config::get('mod'), '999', '"key = value" form');
    is(GOH::Config::get('lab_dir'), 'C:/quoted path', 'quotes and spaces are trimmed');
    {
        local $ENV{GOH_MOD} = '111';
        is(GOH::Config::get('mod'), '111', 'env beats the config file');
    }
    is(GOH::Config::get('nothing', 'dflt'), 'dflt', 'default for a missing key');
    ok(scalar(grep { /game_dir\s+F:\/From\/Conf/ } GOH::Config::describe()), 'describe() shows resolved values');
}
GOH::Config::reset();

# require_game_dir gives a helpful message
{
    local $ENV{GOH_GAME_DIR} = "$tmp/does-not-exist";
    eval { GOH::Config::require_game_dir() };
    like($@, qr/GOH_GAME_DIR.*goh-tools\.conf/s, 'require_game_dir explains how to configure');
}

is(GOH::Config::norm_path('c:\\a\\b\\'), 'C:/a/b', 'norm_path');
done_testing;
