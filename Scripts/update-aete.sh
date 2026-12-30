#!/bin/sh
#
# Writes Tests/testdata/aete/Thing.rsrc again: the resource file that
# Rez makes from Thing.r, an old dictionary ('aete') written for the
# tests.
#
# Rez comes with the command line tools of Xcode. It reads the layout
# of an 'aete' resource in AEUserTermTypes.r, a file of the SDK that
# Thing.r includes through CoreServices.r.
#
#   Scripts/update-aete.sh

set -eu
cd "$(dirname "$0")/.."

data=Tests/testdata/aete
Rez -isysroot "$(xcrun --show-sdk-path)" "$data/Thing.r" -useDF -o "$data/Thing.rsrc"

# Rez leaves in the resource map a number of its own process, which is
# not the same when the file is new and when Rez writes over it. The
# format keeps these two bytes for the memory of the Mac: they are set
# to zero, and the file is then the same in the two cases.
set -- $(od -An -tu1 -j4 -N4 "$data/Thing.rsrc")
map=$(( (($1 * 256 + $2) * 256 + $3) * 256 + $4 ))
printf '\0\0' | dd of="$data/Thing.rsrc" bs=1 seek=$((map + 20)) conv=notrunc 2> /dev/null
