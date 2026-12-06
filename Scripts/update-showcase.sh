#!/bin/sh
#
# Writes the compiled form of the showcase again:
# Tests/testdata/showcase.scpt, from Tests/testdata/showcase.applescript.
#
# The showcase is compiled as an editable script, so it keeps its
# comments. Its source has no date: the compiler reads the text of a
# date with the settings of the Mac, and the source must compile on
# every Mac.
#
# Run it after a change to the source of the showcase. Then write the
# snapshots again with Scripts/update-snapshots.sh, and review the
# difference with `git diff Tests/testdata`.
#
# It calls `osacompile`, which can start an application to read its
# dictionary: the showcase tells the Finder, System Events and TextEdit.
# So it works only with OSATOOL_APPLE_TOOLS set, like the tests that
# call Apple's tools:
#
#   OSATOOL_APPLE_TOOLS=1 Scripts/update-showcase.sh

set -eu
cd "$(dirname "$0")/.."

if [ -z "${OSATOOL_APPLE_TOOLS:-}" ]; then
    echo "update-showcase.sh: set OSATOOL_APPLE_TOOLS=1 to let osacompile run" >&2
    exit 1
fi

osacompile -o Tests/testdata/showcase.scpt Tests/testdata/showcase.applescript
