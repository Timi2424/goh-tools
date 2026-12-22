package GOH::Script;
# GOH::Script - GEM2 script parser, file checks, and extraction of action/term names.
#
# One module because preflight.pl, check-file.pl and check-dictionary.pl need
# exactly the same logic. Two copies of a parser drift apart at the first fix,
# and then one tool stays silent where the other one shouts.
#
# A regex cannot do this: {"name"} in a .mi is a trigger action in one place and a
# unit name in a DLC registry in another. You have to parse the {} tree and look
# at the path.
#
# Two grammars:
#
#   mission script (.mi)        {triggers {"trigger_name"
#                                   {condition {terms {"1.event" ...}}}
#                                   {"fade" {time 3}}          <- action, quoted
#                                   {trigger_on_next "..."}    <- property, bare token
#                               }}
#
#   entity script (.inc/.set)   {"block_name"
#                                   {on spawn
#                                       {link_sound "fall" "..."}   <- action, bare token
#                                   }
#                               }

use strict;
use warnings;

our $VERSION = '0.1.0';

# ---------- comments ----------
# Comment: ';' to the end of the line. Token: {, }, "string", bare word.
#
# Comments are cut without eating the '\n', so the number of newlines before a
# given offset is the same in the stripped text as in the original - line numbers
# stay right even though offsets shift.
#
# A semicolon inside a string is NOT a comment - game files contain " ;".
# Without this exception the cut string left an unpaired quote and the tokenizer
# read the rest of the line as garbage.
sub strip_comments {
    my $t = shift;
    $t =~ s/("(?:[^"\\\n]|\\.)*")|;[^\n]*/defined $1 ? $1 : ''/ge;
    $t;
}

# ---------- file check ----------
# The ONLY copy of this check. There used to be three (preflight, two shell
# deploy scripts) and they drifted: the tab bug lived in one, comment stripping
# in two. Shell scripts call tools/check-file.pl.
#
# Returns a list of problems: { level => 'error'|'warning', line => N, msg => ... }
# (line 0 = the whole file).
sub check_text {
    my $raw = shift;
    my @p;
    my $t = strip_comments($raw);

    # For counting braces cut the CONTENTS of strings too - "{" in a string is not a block.
    (my $nostr = $t) =~ s/"(?:[^"\\\n]|\\.)*"/""/g;

    my $o  = ($nostr =~ tr/{//);
    my $c  = ($nostr =~ tr/}//);
    my $po = ($nostr =~ tr/(//);
    my $pc = ($nostr =~ tr/)//);
    push @p, { level => 'error', line => 0, msg => "braces: $o opening, $c closing" }
        if $o != $c;
    # Parentheses are a WARNING, not an error - measured, not guessed. Across
    # 16k game and mod files braces never mismatch, parentheses do in one: the
    # stock set/multiplayer/units/early/units_eng.set has a developer typo
    # "t()))" in four lines (2975 "(" vs 2980 ")") and the game loads it fine.
    # A hard error would block a file the engine accepts.
    push @p, { level => 'warning', line => 0,
               msg => "parentheses $po/$pc (the game tolerates this, but check whether it is your change)" }
        if $po != $pc;

    # Depth below zero: a close without an open. The totals can balance and the
    # file can still be wrong - hence a separate pass line by line.
    my ($depth, $ln, $negative) = (0, 0, 0);
    for my $w (split /\n/, $nostr, -1) {
        $ln++;
        for my $ch ($w =~ /[{}]/g) {
            $depth += $ch eq '{' ? 1 : -1;
            if ($depth < 0 && !$negative) {
                push @p, { level => 'error', line => $ln, msg => 'closing } without an opening one' };
                $negative = 1;
            }
        }
    }

    # A glued line }{"name" balances and closes to zero - no depth check catches
    # it, and the parser silently swallows the whole block. We look in the text
    # without comments, so an example in a comment does not raise an alarm.
    # Perl, not grep -E: in Git Bash "[ \t]" does not match a tab.
    $ln = 0;
    for my $w (split /\n/, $t, -1) {
        $ln++;
        push @p, { level => 'error', line => $ln,
                   msg => 'glued line }{"name" - the parser will swallow this block' }
            if $w =~ /\}[ \t]*\{"/;
    }

    # Non-ASCII characters outside comments. Polish letters leaked into a GEM2
    # file once already. Warning, not error - no proof that they break parsing.
    $ln = 0;
    for my $w (split /\n/, $t, -1) {
        $ln++;
        next unless $w =~ /[^\x00-\x7f]/;
        push @p, { level => 'warning', line => $ln, msg => 'non-ASCII characters outside a comment' };
        last;
    }
    @p;
}

# ---------- parser ----------
# Returns the root node: { head, q (quoted?), off, kids => [...] }; leaves have leaf => 1.
sub parse {
    my $txt = strip_comments(shift);
    my @stack = ({ head => '', q => 0, kids => [] });
    my $root = $stack[0];
    while ($txt =~ /\G(?:\s+|(\{)|(\})|"([^"]*)"|([^\s{}"]+))/gc) {
        if (defined $1) {
            my $n = { head => undef, q => 0, kids => [] };
            push @{ $stack[-1]{kids} }, $n;
            push @stack, $n;
        }
        elsif (defined $2) { pop @stack if @stack > 1 }
        # Whitespace matches the first alternative without any capture. It used
        # to land here and become an empty leaf - so the "first child" was always
        # whitespace and handling of actions disabled by the editor ('##') never
        # worked.
        elsif (!defined $3 && !defined $4) { next }
        else {
            my ($v, $q, $off) = defined $3 ? ($3, 1, $-[3]) : ($4, 0, $-[4]);
            my $n = $stack[-1];
            if (!defined $n->{head}) { $n->{head} = $v; $n->{q} = $q; $n->{off} = $off }
            else { push @{ $n->{kids} }, { head => $v, q => $q, off => $off, kids => [], leaf => 1 } }
        }
    }
    $root;
}

sub kids_named {
    my ($n, $name) = @_;
    grep { !$_->{leaf} && defined $_->{head} && !$_->{q} && $_->{head} eq $name } @{ $n->{kids} };
}

sub walk {                      # walk($node, sub { ... })
    my ($n, $cb) = @_;
    $cb->($n);
    walk($_, $cb) for grep { !$_->{leaf} } @{ $n->{kids} };
}

sub ident { my $v = shift; defined $v && $v =~ /^[a-z_][a-z0-9_]*$/ }

# Only direct children of {on ...} and of control actions are actions. Deeper
# down sit the parameters of a given action - {health_damage_pierce {effects ...}}
# is a parameter, not an action, and putting it into the comparison clutters it.
#
# delay is a container too: {delay 1.0 {crew_emit}} and {delay 0.6 "name"
# {impulse ...}} - the children are actions fired with a delay. Without this a
# crew_emit inside a delay was invisible to the check.
sub is_container { my $v = shift; $v =~ /^(?:on|if|else|elif|delay|with_\w+|for_each_\w+)$/ }

# Trigger actions can nest: {"switch" {"case" {condition ...} {"timer" ...}}},
# {"if" ...}, {"while" ...}. Every QUOTED CHILD of an action is, in this grammar,
# another action (a case/default branch, an if body). Unquoted children are its
# parameters. A condition inside ({condition {type entities} ...}) is a term.
sub _mi_actions {
    my ($c, $add) = @_;
    return if $c->{leaf} || !defined $c->{head};
    my ($nm, $q, $off) = ($c->{head}, $c->{q}, $c->{off});
    # the editor disables an action by putting '##' in front of its name
    if (!$q && $nm eq '##' && @{ $c->{kids} } && $c->{kids}[0]{q}) {
        ($nm, $q, $off) = ($c->{kids}[0]{head}, 1, $c->{kids}[0]{off});
    }
    return unless $q;
    # "case" and "default" are switch branches, not actions - the dictionary
    # lists them as PARAMETERS of Helper::Thread::eStatementSwitch. Reported as
    # actions they would raise a false alarm on every valid switch.
    $add->($nm, 'mi_action', $off) if ident($nm) && $nm !~ /^(?:case|default)$/;
    for my $k (@{ $c->{kids} }) {
        next if $k->{leaf};
        if ($k->{q}) { _mi_actions($k, $add) }
        elsif (defined $k->{head} && $k->{head} eq 'condition') {
            for my $ty (kids_named($k, 'type')) {
                my ($v) = grep { $_->{leaf} } @{ $ty->{kids} };
                $add->($v->{head}, 'mi_term', $v->{off}) if $v && ident($v->{head});
            }
        }
    }
}

# Trigger: {"name" {condition ...} {actions ...}}. Recognized by shape, not by
# sitting under {triggers}: trigger fragments glued into dcg_script.inc without a
# wrapper were not checked at all otherwise - and those are exactly what reaches
# the game through a mod pak.
sub _trigger {
    my ($t, $add) = @_;
    for my $acts (kids_named($t, 'actions')) {
        _mi_actions($_, $add) for @{ $acts->{kids} };
    }
    for my $cond (kids_named($t, 'condition')) {
        for my $terms (kids_named($cond, 'terms')) {
            for my $tm (@{ $terms->{kids} }) {
                next if $tm->{leaf} || !defined $tm->{head};
                $add->($1, 'mi_term', $tm->{off})
                    if $tm->{head} =~ /^\d+\.([a-z_][a-z0-9_]*)$/;
            }
        }
    }
}

# ---------- name extraction ----------
# Returns { mi => 0/1, ent => 0/1, uses => [ {name, kind, off}, ... ] }
# kind: 'mi_action' | 'mi_term' | 'entity_action'
sub usages {
    my $txt = shift;
    my %out = (mi => 0, ent => 0, uses => []);
    return \%out unless $txt =~ /\{/;
    my $root = parse($txt);
    my $add = sub { push @{ $out{uses} }, { name => $_[0], kind => $_[1], off => $_[2] } };

    walk($root, sub {
        my $n = shift;
        for my $trg (kids_named($n, 'triggers')) {
            $out{mi} = 1;
            for my $t (@{ $trg->{kids} }) {
                _trigger($t, $add) unless $t->{leaf};
            }
        }
    });

    # A fragment without a {triggers} wrapper: triggers at the top level.
    unless ($out{mi}) {
        for my $t (@{ $root->{kids} }) {
            next if $t->{leaf} || !$t->{q};
            next unless kids_named($t, 'actions');
            $out{mi} = 1;
            _trigger($t, $add);
        }
    }

    # entity script: {"block" {on ... {action ...}}}
    my $collect;
    $collect = sub {
        my $n = shift;
        for my $k (@{ $n->{kids} }) {
            next if $k->{leaf} || $k->{q} || !ident($k->{head});
            $add->($k->{head}, 'entity_action', $k->{off});
            $collect->($k) if is_container($k->{head});
        }
    };
    for my $blk (@{ $root->{kids} }) {
        next if $blk->{leaf} || !$blk->{q};
        for my $on (kids_named($blk, 'on')) {
            $out{ent} = 1;
            $collect->($on);
        }
    }
    # Macro body (define "name" {on ...}): a parenthesis is not a block, so the
    # {on ...} of a macro lands at the top level instead of under {"block"}.
    # Without this a crew_emit inside a macro was invisible.
    for my $on (kids_named($root, 'on')) {
        $out{ent} = 1;
        $collect->($on);
    }
    \%out;
}

# Offset -> line number. The newline table is built once per file: counting from
# the start for every hit kills a pass over the whole corpus.
sub line_index {
    # offsets from parse() are counted in the text after cutting comments, so the
    # index must be built from that same text - otherwise line numbers drift
    my $txt = strip_comments(shift);
    my @nl;
    while ($txt =~ /\n/g) { push @nl, $-[0] }
    \@nl;
}
sub line_of {
    my ($nl, $off) = @_;
    return 0 unless defined $off;
    my ($lo, $hi) = (0, scalar @$nl);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi) / 2);
        if ($nl->[$mid] < $off) { $lo = $mid + 1 } else { $hi = $mid }
    }
    $lo + 1;
}

# ---------- dictionary from the binary ----------
# A flat set of every name in tables.txt lies: 18 tables have '?' in the header
# and they are not GEM2 at all, but the Lua standard library (io, os, string,
# bit32) and the Xerces XML parser. They covered up the non-existent term "1.time"
# with os.time and the check let it through.
#
# So each grammar gets its own registry. They really are disjoint, so narrowing
# catches not only names from foreign libraries but also an action written where
# a term belongs.
#
# A registry is recognized by two signals: the C++ class and the module. The class
# is what the engine really instantiates, and a table can live in any module. That
# is how rail_switch and rail_break get in: they sit in eEntityRailway.cpp, but
# they are Interaction::eSwitchRail / eBreakRail - the same kind of action as all
# of eIA_*, and they appear in the stock railway.inc. From the same table railway
# (DDA::eServer) does NOT get in - which is the point.
#
# What counts is the union of both criteria, not the stricter one alone. The class
# alone would cut 'if', 'actor_state' and a few orders that live in helper tables
# with a class outside the family or with no recognized class ('-') - and those are
# real trigger actions. A false alarm on a valid file costs more than a missed
# name: a check that people switch off catches nothing.
our %REGISTRIES = (
    mi_term => {
        class  => qr/^Helper::eTerm_/,
        module => qr/^(?:eHelperConditionTerm\.cpp|eHelperWaypointSelector\.h)$/,
    },
    mi_action => {
        class  => qr/^Helper::(?!eTerm_)/,
        module => qr/^(?:eHelperCommand\w*\.cpp|eHelperThreadStatement\.cpp)$/,
    },
    entity_action => {
        class  => qr/^Interaction::/,
        module => qr/^eIA_\w+\.cpp$/,
    },
);

# Format: '=== 0x... <module.cpp> entries: N', then entries indented by two spaces:
# name, C++ class (or '-'), the rest are accepted parameters.
sub load_dictionary {
    my $file = shift;
    open my $d, '<', $file or return undef;
    local $/ = "\n";
    my %entries;                        # name => [ {module, class}, ... ]
    my $mod = '?';
    while (<$d>) {
        if (/^=== 0x\w+\s+(\S+)/) { $mod = $1; next }
        # the class may be unrecognized ('-'); an entry without a second column
        # must get in too, because a skipped entry is a false alarm on a valid name
        next unless /^  (\S+)(?:\s+(\S+))?/;
        push @{ $entries{$1} }, { module => $mod, class => defined $2 ? $2 : '-' };
    }
    close $d;
    \%entries;
}

# Names valid for one grammar. A name sits in several tables at once, so one
# occurrence that matches the registry is enough.
sub names_for {
    my ($entries, $kind) = @_;
    my $r = $REGISTRIES{$kind} or die "GOH::Script: unknown kind '$kind'\n";
    my %ok;
    for my $name (keys %$entries) {
        for my $w (@{ $entries->{$name} }) {
            next unless $w->{class} =~ $r->{class} || $w->{module} =~ $r->{module};
            $ok{$name} = 1;
            last;
        }
    }
    \%ok;
}

# All three registries at once - for counters and messages.
sub all_names {
    my $entries = shift;
    my %ok;
    for my $r (keys %REGISTRIES) {
        my $z = names_for($entries, $r);
        $ok{$_} = 1 for keys %$z;
    }
    \%ok;
}

1;
