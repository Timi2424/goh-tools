#!/bin/bash
# install-skills.sh - copy the Claude Code skills from this repo to ~/.claude/skills
#
#   bash install-skills.sh
#
# The repo is the source of truth (versioned, shared between projects);
# ~/.claude/skills is a copy, so the skills work in a session opened in any folder
# (e.g. in the game folder or in a project repo). Projects may have their own
# installers that call this script - see README, section "Claude Code".
#
# The guard hook (hooks/guard.pl) is NOT installed here: a project wires it into its
# own settings, with its own configuration (guard.conf).

set -e
export PATH=/usr/bin:/bin:$PATH
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$HOME/.claude/skills"
mkdir -p "$DEST"
for d in "$REPO"/.claude/skills/*/; do
    n=$(basename "$d")
    rm -rf "${DEST:?}/$n" && cp -r "$d" "$DEST/$n"
    echo "skill: $n -> $DEST/$n"
done

# Skills renamed in 0.1.0: drop the old copies so they do not show up twice.
for old in zapis-kampanii; do
    if [ -f "$DEST/$old/SKILL.md" ] && grep -q 'name: zapis-kampanii' "$DEST/$old/SKILL.md"; then
        rm -rf "${DEST:?}/$old"
        echo "removed old skill name: $old (now campaign-save)"
    fi
done
