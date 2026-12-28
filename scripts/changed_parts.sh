#!/bin/sh
# Prints which parts of the repository a change needs built and tested,
# as "engine=true" lines for GitHub Actions.
#
# Usage: scripts/changed_parts.sh BASE_COMMIT
#
# Without a usable base (a new branch, say), everything counts as
# changed: running too much is safe, skipping something is not.
base=$1
engine=false macos=false windows=false

# --no-renames: a file that moves changes the part it leaves as well.
if ! files=$(git diff --name-only --no-renames "$base...HEAD" 2>/dev/null); then
    printf 'engine=true\nmacos=true\nwindows=true\n'
    exit 0
fi

while IFS= read -r file; do
    case "$file" in
        "") ;;
        # Not built or tested anywhere.
        *.md | docs/* | LICENSE | apps/*/LICENSE*) ;;
        apps/macos/*) macos=true ;;
        apps/windows/*) windows=true ;;
        # Tests and benchmarks of the engine: no app is built from them.
        tests/* | docker/* | .dockerignore | scripts/bench.py | scripts/macos_check.sh) engine=true ;;
        # The engine, the shared example output, CI itself, and anything
        # new: both apps are built from the engine.
        *) engine=true macos=true windows=true ;;
    esac
done <<EOF
$files
EOF
printf 'engine=%s\nmacos=%s\nwindows=%s\n' "$engine" "$macos" "$windows"
