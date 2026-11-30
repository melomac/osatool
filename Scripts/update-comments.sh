#!/bin/sh
#
# Writes the compiled form and the expected source of the scripts with
# comments and empty lines again: Tests/testdata/comments/<name>.scpt
# and <name>.expected.applescript, from <name>.applescript.
#
# An editable script keeps its comments, its empty lines and where its
# `using terms from` blocks end, so each one is compiled as an editable
# script. A script whose name starts with `run_only_` is
# compiled run-only: it shows what such a script keeps, or what its
# code alone says.
#
# Run it after a change to one of these sources, or when a change to
# the output is wanted. Review the difference with
# `git diff Tests/testdata/comments`.
#
# It calls `osacompile`, so it works only with OSATOOL_APPLE_TOOLS set,
# like the tests that call Apple's tools. None of these scripts tells
# an application.
#
#   OSATOOL_APPLE_TOOLS=1 Scripts/update-comments.sh

set -eu
cd "$(dirname "$0")/.."

if [ -z "${OSATOOL_APPLE_TOOLS:-}" ]; then
    echo "update-comments.sh: set OSATOOL_APPLE_TOOLS=1 to let osacompile run" >&2
    exit 1
fi

swift build
TOOL=".build/debug/osatool"

for file in Tests/testdata/comments/*.applescript; do
    case "$file" in
        *.expected.applescript) continue ;;
    esac
    name=$(basename "$file" .applescript)
    case "$name" in
        run_only_*) flag="-x" ;;
        *) flag="" ;;
    esac
    # shellcheck disable=SC2086
    osacompile $flag -o "Tests/testdata/comments/$name.scpt" "$file"
    "$TOOL" decompile --strict "Tests/testdata/comments/$name.scpt" > "Tests/testdata/comments/$name.expected.applescript" 2> /dev/null
done
