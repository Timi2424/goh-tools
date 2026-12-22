package GOH::Config;
# GOH::Config - where the game, the Workshop mods and the user profile live.
#
#   use lib "$FindBin::RealBin/../lib";
#   use GOH::Config;
#   my $game = GOH::Config::require_game_dir();   # dies with a helpful message
#   my $mod  = GOH::Config::mod_dir('3359417100'); # Workshop id or a path
#
# Every path is resolved in the same order, first hit wins:
#
#   1. environment variable   GOH_GAME_DIR, GOH_WORKSHOP_DIR, GOH_USER_DIR, GOH_MOD, ...
#                             (GOH_<KEY> for any key below, upper-cased)
#   2. config file            $GOH_TOOLS_CONFIG, else <repo>/goh-tools.conf,
#                             else ~/.config/goh-tools/goh-tools.conf
#   3. auto-detection         Steam libraries from libraryfolders.vdf
#                             (Windows registry / default install paths / Linux Steam)
#
# Config file format: one "key: value" per line ("key = value" works too), '#' starts
# a comment. See goh-tools.conf.example for every key.
#
# Paths are returned with forward slashes and without a trailing slash. They work
# with both the Git for Windows perl (MSYS) and Strawberry Perl.

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec;
use Cwd qw(abs_path);

our $VERSION = '0.1.0';

our $APP_ID      = '400750';                          # Call to Arms - Gates of Hell: Ostfront
our $INSTALL_DIR = 'Call to Arms - Gates of Hell';    # default steamapps/common/<this>

my $ROOT = abs_path(dirname(abs_path(__FILE__)) . '/../..');
sub root { $ROOT }

# ---------------------------------------------------------------- helpers

# "c:\foo\bar\" -> "C:/foo/bar"
sub norm_path {
    my $p = shift;
    return undef unless defined $p && length $p;
    $p =~ s{\\}{/}g;
    $p =~ s{^([a-z]):}{\U$1:};
    $p =~ s{(?<=.)/+$}{};
    $p;
}

# ---------------------------------------------------------------- config file

my ($CONF, $CONF_FILE);

sub config_file {
    return $CONF_FILE if defined $CONF_FILE;
    # An explicit GOH_TOOLS_CONFIG wins even when the file does not exist
    # (tests point it at nothing to get a clean slate).
    if (defined $ENV{GOH_TOOLS_CONFIG}) {
        return $CONF_FILE = -f $ENV{GOH_TOOLS_CONFIG} ? $ENV{GOH_TOOLS_CONFIG} : '';
    }
    my $home = $ENV{HOME} // $ENV{USERPROFILE} // '';
    for my $f ("$ROOT/goh-tools.conf", "$home/.config/goh-tools/goh-tools.conf") {
        next unless defined $f && length $f;
        return $CONF_FILE = $f if -f $f;
    }
    return $CONF_FILE = '';
}

sub _conf {
    return $CONF if $CONF;
    $CONF = {};
    my $f = config_file() or return $CONF;
    open my $h, '<', $f or return $CONF;
    local $/ = "\n";
    while (my $l = <$h>) {
        $l =~ s/\r?\n$//;
        next if $l =~ /^\s*(#|$)/;
        my ($k, $v) = $l =~ /^\s*([\w.-]+)\s*[:=]\s*(.*?)\s*$/ or next;
        $v =~ s/^"(.*)"$/$1/;
        $CONF->{lc $k} = $v;
    }
    close $h;
    $CONF;
}

# Any setting: env GOH_<KEY> beats the config file. Undef when unset.
sub get {
    my ($key, $default) = @_;
    my $env = 'GOH_' . uc($key =~ s/[.-]/_/gr);
    return $ENV{$env} if defined $ENV{$env} && length $ENV{$env};
    my $v = _conf()->{lc $key};
    return defined $v && length $v ? $v : $default;
}

# For tests: forget cached config and detection results.
sub reset { undef $CONF; undef $CONF_FILE; undef @GOH::Config::_LIBS }

# ---------------------------------------------------------------- Steam detection

sub _is_windows { $^O eq 'MSWin32' || $^O eq 'cygwin' || $^O eq 'msys' }

sub _registry_steam {
    return () unless _is_windows();
    my @out;
    # MSYS rewrites arguments that start with "/" (so "/v" became a path);
    # MSYS2_ARG_CONV_EXCL turns that off for this one call.
    local $ENV{MSYS2_ARG_CONV_EXCL} = '*';
    for my $q (['HKCU\\Software\\Valve\\Steam', 'SteamPath'],
               ['HKLM\\SOFTWARE\\WOW6432Node\\Valve\\Steam', 'InstallPath']) {
        my $r = `reg query "$q->[0]" /v $q->[1] 2>&1`;
        push @out, $1 if defined $r && $r =~ /$q->[1]\s+REG_\w+\s+(.+?)\s*$/m;
    }
    @out;
}

sub steam_roots {
    my @c;
    push @c, get('steam_dir') if get('steam_dir');
    if (_is_windows()) {
        push @c, 'C:/Program Files (x86)/Steam', 'C:/Program Files/Steam';
    } else {
        my $h = $ENV{HOME} // '';
        push @c, "$h/.steam/steam", "$h/.local/share/Steam",
                 "$h/.var/app/com.valvesoftware.Steam/.local/share/Steam";
    }
    my @found = grep { -d "$_/steamapps" } map { norm_path($_) } @c;
    # The registry costs a process spawn - only ask when the usual places are empty.
    @found = grep { -d "$_/steamapps" } map { norm_path($_) } _registry_steam() unless @found;
    my %seen;
    grep { !$seen{lc $_}++ } @found;
}

# Every Steam library folder (the ones listed in libraryfolders.vdf), roots first.
our @_LIBS;
sub steam_libraries {
    return @_LIBS if @_LIBS;
    my @libs;
    for my $root (steam_roots()) {
        push @libs, $root;
        for my $vdf ("$root/steamapps/libraryfolders.vdf", "$root/config/libraryfolders.vdf") {
            open my $h, '<', $vdf or next;
            local $/ = "\n";
            while (<$h>) {
                # new format: "path" "D:\\SteamLibrary"; old format: "1" "D:\\SteamLibrary"
                next unless /^\s*"(?:path|\d+)"\s+"([^"]+)"/;
                my $p = $1;
                $p =~ s/\\\\/\\/g;
                push @libs, norm_path($p) if $p =~ m{[/\\]};
            }
            close $h;
            last;
        }
    }
    my %seen;
    @_LIBS = grep { -d "$_/steamapps" && !$seen{lc $_}++ } @libs;
}

# Library that holds the game: appmanifest_400750.acf says the install folder name.
sub _game_library {
    for my $lib (steam_libraries()) {
        my $acf = "$lib/steamapps/appmanifest_$APP_ID.acf";
        my $dir = $INSTALL_DIR;
        if (open my $h, '<', $acf) {
            local $/;
            my $t = <$h>;
            close $h;
            $dir = $1 if $t =~ /"installdir"\s+"([^"]+)"/;
        }
        my $game = "$lib/steamapps/common/$dir";
        return ($lib, $game) if -d $game;
    }
    return;
}

# ---------------------------------------------------------------- public paths

# Game install folder (the one with resource/ and binaries/), or undef.
sub game_dir {
    my $g = get('game_dir') // $ENV{GOH_GRA};        # GOH_GRA: name used before 0.1.0
    return norm_path($g) if defined $g;
    my (undef, $game) = _game_library();
    $game;
}

sub require_game_dir {
    my $g = game_dir();
    return $g if defined $g && -d $g;
    die "Gates of Hell installation not found"
      . (defined $g ? " at '$g'" : '') . ".\n"
      . "Set GOH_GAME_DIR, or game_dir in goh-tools.conf (copy goh-tools.conf.example).\n"
      . "Run 'goh config' to see what was detected.\n";
}

# Workshop content for the game: steamapps/workshop/content/400750.
sub workshop_dir {
    my $w = get('workshop_dir');
    return norm_path($w) if defined $w;
    my ($lib) = _game_library();
    my @try = ($lib ? ($lib) : (), steam_libraries());
    for my $l (@try) {
        my $d = "$l/steamapps/workshop/content/$APP_ID";
        return $d if -d $d;
    }
    $lib ? "$lib/steamapps/workshop/content/$APP_ID" : undef;
}

# "Documents/My Games/gates of hell": profiles, log/game.log, log/minidumps, screenshots.
sub user_dir {
    my $u = get('user_dir');
    return norm_path($u) if defined $u;
    my @try;
    if (_is_windows()) {
        my $docs = _windows_documents();
        push @try, "$docs/My Games/gates of hell" if $docs;
    } else {
        # Proton prefix
        push @try, "$_/steamapps/compatdata/$APP_ID/pfx/drive_c/users/steamuser/Documents/My Games/gates of hell"
            for steam_libraries();
    }
    for (@try) { return $_ if -d $_ }
    $try[0];
}

sub _windows_documents {
    my $up = $ENV{USERPROFILE};
    if (!$up && $^O eq 'cygwin' && $ENV{HOME}) { $up = $ENV{HOME} }
    return undef unless $up;
    $up = norm_path($up);
    # cygwin/MSYS: /c/Users/x or /cygdrive/c/Users/x -> C:/Users/x
    $up =~ s{^/(?:cygdrive/)?([a-z])/}{\U$1:/}i;
    "$up/Documents";
}

# A mod folder: Workshop id ("3359417100"), an absolute/relative path, or the
# configured default ("mod" key / GOH_MOD). Undef when nothing is set.
sub mod_dir {
    my $spec = shift // get('mod');            # undef (option not given) = the configured mod
    return undef unless defined $spec && length $spec;
    if ($spec =~ /^\d+$/) {
        my $w = workshop_dir() or return undef;
        return "$w/$spec";
    }
    if ($spec !~ m{[/\\]}) {                         # bare name: a local mod in <game>/mods
        my $g = game_dir();
        return "$g/mods/$spec" if $g && -d "$g/mods/$spec";
    }
    norm_path($spec);
}

# ---------------------------------------------------------------- report

# Lines for `goh config`: what was resolved and from where.
sub describe {
    my @l;
    my $src = sub {
        my $k = shift;
        my $env = 'GOH_' . uc $k;
        return "env $env" if defined $ENV{$env} && length $ENV{$env};
        return 'config'   if defined _conf()->{$k};
        return 'detected';
    };
    push @l, sprintf "%-14s %s", 'goh-tools', "$ROOT (v$VERSION)";
    push @l, sprintf "%-14s %s", 'config file', config_file() || '(none - copy goh-tools.conf.example to goh-tools.conf)';
    push @l, sprintf "%-14s %s", 'steam libs', join(', ', steam_libraries()) || '(none found)';
    for my $k (qw(game_dir workshop_dir user_dir)) {
        my $v = { game_dir => \&game_dir, workshop_dir => \&workshop_dir, user_dir => \&user_dir }->{$k}->();
        push @l, sprintf "%-14s %s%s  [%s]", $k, $v // '(not found)',
            (defined $v && !-d $v ? '  (MISSING)' : ''), $src->($k);
    }
    my $m = mod_dir();
    push @l, sprintf "%-14s %s", 'mod', defined $m ? "$m" . (-d $m ? '' : '  (MISSING)') : '(not set)';
    for my $k (qw(package_dir lab_dir patch_dir)) {
        my $v = get($k);
        push @l, sprintf "%-14s %s", $k, defined $v ? $v : '(not set)';
    }
    @l;
}

1;
