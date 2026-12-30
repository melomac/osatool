#!/bin/sh
#
# Writes the files Tests/testdata/compiled/<name>.expected.applescript
# again from the current build. Run it only when a change to the output
# is wanted, then review the difference with
# `git diff Tests/testdata/compiled`.
#
# The fixtures named in Tests/testdata/compiled/strings-pass.txt are
# decompiled with the `strings` pass. The test that reads them takes
# the names from the same file.

set -eu
cd "$(dirname "$0")/.."

swift build
TOOL=".build/debug/osatool"

for file in Tests/testdata/compiled/*.scpt; do
    name=$(basename "$file" .scpt)
    if grep -qxF "$name" Tests/testdata/compiled/strings-pass.txt; then
        pass="--pass strings"
    else
        pass=""
    fi
    # shellcheck disable=SC2086
    "$TOOL" decompile --strict $pass "$file" > "Tests/testdata/compiled/$name.expected.applescript"
done
