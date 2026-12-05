#!/bin/sh
#
# Writes the files of Tests/testdata/forks again:
#
#   hello.rsrc              the resource fork that `osacompile -r scpt:128`
#                           writes for hello.applescript, as a file
#   hello.appledouble       the AppleDouble file that `ditto` makes for
#                           the same compiled file, in an archive
#   hello-javascript.rsrc   the resource fork for Tests/testdata/jxa/hello.js,
#                           compiled as JavaScript
#
# A file of the repository cannot have a resource fork: git keeps the
# data of a file only. So the bytes of the fork are kept as the data of
# a file, which is also what a resource file is.
#
# The compiled files are made in a temporary folder. Every extended
# attribute other than the fork is removed before `ditto` reads the
# file: an AppleDouble file holds them all.
#
# It calls `osacompile`, so it works only with OSATOOL_APPLE_TOOLS set,
# like the tests that call Apple's tools:
#
#   OSATOOL_APPLE_TOOLS=1 Scripts/update-forks.sh

set -eu
cd "$(dirname "$0")/.."

if [ -z "${OSATOOL_APPLE_TOOLS:-}" ]; then
    echo "update-forks.sh: set OSATOOL_APPLE_TOOLS=1 to let osacompile run" >&2
    exit 1
fi

data=Tests/testdata/forks
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

osacompile -r scpt:128 -o "$work/hello.scpt" "$data/hello.applescript"
osacompile -l JavaScript -r scpt:128 -o "$work/hello-javascript.scpt" Tests/testdata/jxa/hello.js
for file in "$work/hello.scpt" "$work/hello-javascript.scpt"; do
    for name in $(xattr "$file"); do
        [ "$name" = com.apple.ResourceFork ] || xattr -d "$name" "$file"
    done
done

cat "$work/hello.scpt/..namedfork/rsrc" > "$data/hello.rsrc"
cat "$work/hello-javascript.scpt/..namedfork/rsrc" > "$data/hello-javascript.rsrc"

# `--sequesterRsrc` puts the AppleDouble file in the folder __MACOSX of the archive.
ditto -c -k --sequesterRsrc "$work/hello.scpt" "$work/hello.zip"
unzip -q -o "$work/hello.zip" -d "$work/unpacked"
cp "$work/unpacked/__MACOSX/._hello.scpt" "$data/hello.appledouble"
