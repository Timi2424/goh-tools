#!/bin/bash
# DEPRECATED alias (pre-0.1.0 Polish name) for install-skills.sh - project installers
# still call this path. Will be removed in 0.2.0.
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/install-skills.sh" "$@"
