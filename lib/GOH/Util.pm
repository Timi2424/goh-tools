package GOH::Util;
# GOH::Util - small helpers shared by the command-line tools.

use strict;
use warnings;
use Exporter 'import';

our $VERSION   = '0.1.0';
our @EXPORT_OK = qw(slurp walk_files is_running win_path usage_exit);

# Whole file as bytes; '' when it cannot be read.
sub slurp {
    open my $h, '<:raw', $_[0] or return '';
    local $/;
    my $c = <$h>;
    close $h;
    $c // '';
}

# Every file under $dir, as paths relative to $dir ("a/b/c.set"), sorted.
sub walk_files {
    my ($dir) = @_;
    my @out;
    my $rec;
    $rec = sub {
        my ($d, $pre) = @_;
        opendir(my $h, $d) or return;
        for my $e (sort grep { !/^\.\.?$/ } readdir $h) {
            my $p = "$d/$e";
            my $r = length $pre ? "$pre/$e" : $e;
            if (-d $p) { $rec->($p, $r) } else { push @out, $r }
        }
        closedir $h;
    };
    $rec->($dir, '');
    @out;
}

# Is a Windows process with this image name running? ('call_to_arms.exe')
# Always false outside Windows.
sub is_running {
    my $image = shift;
    return 0 unless $^O eq 'MSWin32' || $^O eq 'cygwin' || $^O eq 'msys';
    # Git Bash rewrites arguments starting with "/": "/FI" became
    # "C:/Program Files/Git/FI" and tasklist returned nothing - everything looked
    # closed, even a running Steam. Turn that conversion off.
    local $ENV{MSYS2_ARG_CONV_EXCL} = '*';
    my $out = `tasklist /FI "IMAGENAME eq $image" /NH 2>&1` // '';
    $out =~ /\Q$image\E/i ? 1 : 0;
}

# "/c/x/y" or "C:/x/y" -> "C:\x\y" (for messages and Windows programs)
sub win_path {
    my $p = shift;
    $p =~ s{^/([a-z])/}{\U$1:/}i;
    $p =~ s{/}{\\}g;
    $p;
}

# Print the usage text and exit: 0 for --help, 2 for a wrong call.
sub usage_exit {
    my ($text, $code) = @_;
    $code //= 0;
    my $fh = $code ? \*STDERR : \*STDOUT;
    print $fh $text;
    exit $code;
}

1;
