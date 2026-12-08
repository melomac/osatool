#!/bin/sh
#
# Builds a libFuzzer target and runs it.
#
#   Scripts/fuzz.sh                      fuzz until stopped with Ctrl-C
#   Scripts/fuzz.sh -max_total_time=300  fuzz for 5 minutes
#   Scripts/fuzz.sh -fork=8 -ignore_crashes=1 -ignore_timeouts=1 -ignore_ooms=1
#                                        use 8 processes and go on after a finding
#   Scripts/fuzz.sh Fuzz/artifacts/crash-…   run one saved input again
#
# There are four targets. The first word chooses one:
#
#   Scripts/fuzz.sh scripts …       compiled scripts: disassemble and decompile
#                                   (the default, when the first word is no target)
#   Scripts/fuzz.sh bytecode …      the code of one function: the checks of its
#                                   shape and of its stack, and the rebuilding of
#                                   its statements
#   Scripts/fuzz.sh terminology …   the files `osatool terminology learn` reads:
#                                   a saved terminology file, a .sdef, a script
#                                   suite
#   Scripts/fuzz.sh containers …    the files that hold a script: a resource
#                                   fork, an AppleDouble file, a script inside
#                                   other data
#
# Every other argument is given to libFuzzer as is (see `-help=1`).
#
# Folders (none of them in git):
#   Fuzz/corpus               inputs libFuzzer keeps between runs, for scripts
#   Fuzz/corpus-bytecode      the same, for bytecode
#   Fuzz/corpus-terminology   the same, for terminology
#   Fuzz/corpus-containers    the same, for containers
#   Fuzz/artifacts            inputs that crash, hang or use too much memory;
#                             the name of a terminology finding starts with
#                             `terminology-`, the one of a bytecode finding
#                             with `bytecode-`, and the one of a containers
#                             finding with `containers-`
#
# Seeds are copied into the corpus at every start, so a new test file is
# fuzzed too: the sample scripts, the compiled probes and the scripts with
# comments of Tests/testdata, for bytecode the code of each function of
# the first two, for terminology some small files made here, and for
# containers the forks of Tests/testdata with some files made here.
#
# libFuzzer is not part of Xcode's Swift. A swift.org toolchain is needed
# (for example one installed with swiftly).
#
# Set SANITIZE=fuzzer,address to also check memory errors (slower). A run
# may then use 16 GB of memory, and not 2 GB: see MEMORY below.

set -eu
cd "$(dirname "$0")/.."

TARGET=scripts
case "${1:-}" in
    scripts | bytecode | terminology | containers)
        TARGET=$1
        shift
        ;;
esac

SANITIZE="${SANITIZE:-fuzzer}"
# The memory that a run may use, in megabytes. The address sanitizer
# keeps the memory that the program frees, to find a later use of it: one
# pass over the corpus of scripts then uses 4.6 GB, and 170 MB without
# it. So a run with the sanitizer may use more. One allocation of 2 GB
# still stops it, as it stops a run without the sanitizer. MEMORY is one
# flag or two: it is written without quotes where it is used.
case "$SANITIZE" in
    *address*) MEMORY="-rss_limit_mb=16384 -malloc_limit_mb=2048" ;;
    *) MEMORY="-rss_limit_mb=2048" ;;
esac
BUILD=".build-fuzz"
if [ "$TARGET" = scripts ]; then
    PRODUCT=osatool-fuzz
    CORPUS=Fuzz/corpus
    DICTIONARY=Fuzz/osatool.dict
    PREFIX=Fuzz/artifacts/
    MAX_LEN=65536
elif [ "$TARGET" = bytecode ]; then
    PRODUCT=osatool-fuzz-bytecode
    CORPUS=Fuzz/corpus-bytecode
    DICTIONARY=Fuzz/bytecode.dict
    PREFIX=Fuzz/artifacts/bytecode-
    MAX_LEN=4096
elif [ "$TARGET" = terminology ]; then
    PRODUCT=osatool-fuzz-terminology
    CORPUS=Fuzz/corpus-terminology
    DICTIONARY=Fuzz/terminology.dict
    PREFIX=Fuzz/artifacts/terminology-
    MAX_LEN=16384
else
    PRODUCT=osatool-fuzz-containers
    CORPUS=Fuzz/corpus-containers
    DICTIONARY=Fuzz/containers.dict
    PREFIX=Fuzz/artifacts/containers-
    MAX_LEN=16384
fi

# The package names these folders, so they are made before it is built.
mkdir -p Fuzz/corpus Fuzz/corpus-bytecode Fuzz/corpus-terminology Fuzz/corpus-containers Fuzz/artifacts

OSATOOL_FUZZ=1 swift build -c release --product "$PRODUCT" --scratch-path "$BUILD" \
    -Xswiftc "-sanitize=$SANITIZE" -Xswiftc -g

FUZZER="$BUILD/release/$PRODUCT"

# With a file argument, libFuzzer only runs that file: no corpus is needed.
for argument in "$@"; do
    if [ -f "$argument" ]; then
        exec "$FUZZER" -timeout=10 $MEMORY "$@"
    fi
done

# Copies a seed into the corpus, unless a file of this name is there.
seed() {
    [ -e "$CORPUS/$2" ] || cp "$1" "$CORPUS/$2"
}

# Writes the compiled probes into a folder, each one as a file. They are
# kept as base64 text, one after the other.
probes() {
    for file in Tests/testdata/probes/*.compiled.txt; do
        group=$(basename "$file" .compiled.txt)
        awk -v out="$1/probe-$group-" '
            /^--- / { if (name) close(name); count++; name = out count ".b64"; next }
            name { print > name }
        ' "$file"
    done
    for file in "$1"/*.b64; do
        base64 -D -i "$file" -o "${file%.b64}.scpt"
        rm "$file"
    done
}

if [ "$TARGET" = scripts ]; then
    for file in Tests/testdata/*.scpt Tests/testdata/compiled/*.scpt; do
        seed "$file" "$(basename "$file")"
    done
    for file in Tests/testdata/backrefs/*.scpt; do
        seed "$file" "backrefs-$(basename "$file")"
    done
    for file in Tests/testdata/jxa/*.scpt; do
        seed "$file" "jxa-$(basename "$file")"
    done
    # Scripts that keep their source: its comments, its empty lines and
    # the forms of its statements are read from records of their own.
    for file in Tests/testdata/comments/*.scpt; do
        seed "$file" "comments-$(basename "$file")"
    done
    WORK=$(mktemp -d)
    probes "$WORK"
    for file in "$WORK"/*.scpt; do
        seed "$file" "$(basename "$file")"
    done
    rm -r "$WORK"
elif [ "$TARGET" = bytecode ]; then
    # The code of each function of the sample scripts and of the probes,
    # after one byte for the number of its variables. The listing in JSON
    # has the bytes of each instruction, in hexadecimal.
    swift build --product osatool
    TOOL=.build/debug/osatool
    WORK=$(mktemp -d)
    mkdir "$WORK/scripts" "$WORK/code"
    cp Tests/testdata/*.scpt Tests/testdata/compiled/*.scpt "$WORK/scripts/"
    probes "$WORK/scripts"
    for file in "$WORK"/scripts/*.scpt; do
        "$TOOL" disassemble --json "$file" 2> /dev/null | awk -F'"' -v out="$WORK/code/$(basename "$file" .scpt)-" '
            /"instructions": \[/ { if (name) close(name); count++; name = out count ".hex"; printf "03" > name; next }
            /"hidden_instructions"/ { name = "" }
            name && /"raw_hex"/ { printf "%s", $4 > name }
        ' || true
    done
    for file in "$WORK"/code/*.hex; do
        name=$(basename "$file" .hex)
        [ -e "$CORPUS/$name" ] || xxd -r -p "$file" "$CORPUS/$name"
    done
    rm -r "$WORK"
elif [ "$TARGET" = containers ]; then
    # The forks of the tests, two small scripts, and files made from
    # them here: scripts inside other data, and an AppleSingle file.
    WORK=$(mktemp -d)
    SCRIPT=Tests/testdata/renamed-handler.scpt
    JXA=Tests/testdata/jxa/hello.scpt
    FORK=Tests/testdata/forks/hello.rsrc
    cp Tests/testdata/forks/hello.rsrc Tests/testdata/forks/hello-javascript.rsrc Tests/testdata/forks/hello.appledouble "$WORK/"
    cp "$SCRIPT" "$WORK/script.scpt"
    cp "$JXA" "$WORK/jxa.scpt"
    # A script after other bytes, two scripts with bytes between them, and a script after a `#!` line.
    { printf 'other data before a script \000\001'; cat "$SCRIPT"; printf 'and after it'; } > "$WORK/inside.bin"
    { printf '\312\376\272\276'; cat "$SCRIPT"; printf '\000\000'; cat "$JXA"; printf '\000'; } > "$WORK/two-inside.bin"
    { printf '#!/usr/bin/osascript\n'; cat "$SCRIPT"; } > "$WORK/hashbang.scpt"
    # A number of four bytes, the high byte first.
    number() {
        printf "\\$(printf '%03o' $(($1 >> 24 & 255)))\\$(printf '%03o' $(($1 >> 16 & 255)))\\$(printf '%03o' $(($1 >> 8 & 255)))\\$(printf '%03o' $(($1 & 255)))"
    }
    # An AppleSingle file: the magic, the version, 16 bytes, the number of
    # parts, then for each part its kind, its place and its size.
    DATA_SIZE=$(wc -c < "$SCRIPT")
    FORK_SIZE=$(wc -c < "$FORK")
    {
        printf '\000\005\026\000\000\002\000\000Mac OS X        \000\002'
        number 1; number 50; number "$DATA_SIZE"
        number 2; number $((50 + DATA_SIZE)); number "$FORK_SIZE"
        cat "$SCRIPT" "$FORK"
    } > "$WORK/hello.applesingle"
    for file in "$WORK"/*; do
        seed "$file" "$(basename "$file")"
    done
    rm -r "$WORK"
else
    # Small files of each kind, and what the tool itself writes from them.
    swift build --product osatool
    WORK=$(mktemp -d)
    cat > "$WORK/seed.sdef" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE dictionary SYSTEM "file://localhost/System/Library/DTDs/sdef.dtd">
<dictionary title="Seed" xmlns:xi="http://www.w3.org/2003/XInclude">
  <xi:include href="file:///System/Library/ScriptingDefinitions/CocoaStandard.sdef" xpointer="xpointer(/dictionary/suite)"/>
  <suite name="Seed Suite" code="seeD">
    <record-type name="polish reply" code="plrp">
      <property name="shine" code="shin" type="integer"/>
    </record-type>
    <value-type name="specifier" code="obj "/>
    <enumeration name="save options" code="savo">
      <enumerator name="yes" code="yes "/>
      <enumerator name="no" code="no  "/>
    </enumeration>
    <command name="polish" code="seeDplsh">
      <direct-parameter type="specifier"/>
      <parameter name="with" code="with" type="text" optional="yes"/>
      <parameter name="quickly" code="quik" type="boolean"/>
    </command>
    <class name="gadget" code="gdgt" plural="gadgets">
      <property name="name" code="pnam" type="text"><synonym code="pnm2"/></property>
      <element type="widget"/>
      <contents name="contents" code="pcnt" type="text"/>
    </class>
    <class-extension extends="application">
      <property name="frontmost" code="pisf" type="boolean" access="r"/>
    </class-extension>
  </suite>
</dictionary>
EOF
    cat > "$WORK/seed.scriptSuite" <<'EOF'
{
    "Name" = "Seed";
    "AppleEventCode" = "seeD";
    "Classes" = { "Gadget" = { "AppleEventCode" = "gdgt"; "Attributes" = { "title" = { "AppleEventCode" = "titl"; "Type" = "NSString"; }; }; }; };
    "Commands" = { "Polish" = { "AppleEventClassCode" = "seeD"; "AppleEventCode" = "plsh"; "Arguments" = { "Quickly" = { "AppleEventCode" = "quik"; "Type" = "NSNumber<Bool>"; }; }; }; };
    "Enumerations" = { "Shade" = { "AppleEventCode" = "shad"; "Enumerators" = { "Dark" = "dark"; }; }; };
}
EOF
    cat > "$WORK/seed.scriptTerminology" <<'EOF'
{
    "Classes" = { "Gadget" = { "Name" = "gadget"; "PluralName" = "gadgets"; "Attributes" = { "title" = { "Name" = "title"; }; }; }; };
    "Commands" = { "Polish" = { "Name" = "polish"; "Arguments" = { "Quickly" = { "Name" = "quickly"; }; }; }; };
    "Enumerations" = { "Shade" = { "Dark" = { "Name" = "dark"; }; }; };
}
EOF
    cat > "$WORK/seed-language.json" <<'EOF'
{ "schema_version": 1, "source": "seed",
  "commands": [{ "code": "aevtquit", "name": "quit", "has_direct_parameter": true, "parameters": [{ "code": "savo", "name": "saving", "type": "savo" }] }],
  "terms": [{ "code": "pnam", "name": "name" }],
  "enumerations": [{ "group": "savo", "code": "yes ", "name": "yes" }],
  "reserved_words": ["repeat", "end"],
  "variable_words": [{ "code": "pnam", "name": "name" }] }
EOF
    TOOL=.build/debug/osatool
    "$TOOL" terminology learn --output "$WORK/seed-store.json" "$WORK/seed.sdef" "$WORK/seed.scriptSuite" "$WORK/seed-language.json" > /dev/null
    "$TOOL" terminology learn --compact --output "$WORK/seed-store-compact.json" "$WORK/seed-store.json" > /dev/null
    "$TOOL" terminology learn --compact --compress --output "$WORK/seed-store.sref" "$WORK/seed-store.json" > /dev/null
    plutil -convert binary1 -o "$WORK/seed-binary.scriptSuite" "$WORK/seed.scriptSuite"
    plutil -convert xml1 -o "$WORK/seed-xml.scriptTerminology" "$WORK/seed.scriptTerminology"
    for file in "$WORK"/seed*; do
        seed "$file" "$(basename "$file")"
    done
    rm -r "$WORK"
fi

exec "$FUZZER" \
    -dict="$DICTIONARY" \
    -artifact_prefix="$PREFIX" \
    -max_len="$MAX_LEN" \
    -timeout=10 \
    $MEMORY \
    "$@" \
    "$CORPUS"
