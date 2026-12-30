#!/bin/sh
#
# Builds the libFuzzer targets and runs them.
#
#   Scripts/fuzz.sh                      fuzz the five targets at the same
#                                        time, until stopped with Ctrl-C
#   Scripts/fuzz.sh -max_total_time=300  the same, for 5 minutes
#   Scripts/fuzz.sh containers           fuzz one target
#   Scripts/fuzz.sh -ignore_crashes=0 -ignore_timeouts=0 -ignore_ooms=0
#                                        stop a target at its first finding
#   Scripts/fuzz.sh .build/fuzz/artifacts/containers/crash-…
#                                        run one saved input again
#   Scripts/fuzz.sh merge                make the corpora small again
#   Scripts/fuzz.sh merge ~/fuzz/other   take the corpora of another tree
#   Scripts/fuzz.sh coverage             report the code that the corpora reach
#
# There are five targets. The first word chooses one. When the first
# word is no target, the five run at the same time:
#
#   Scripts/fuzz.sh scripts …       compiled scripts: disassemble and decompile
#   Scripts/fuzz.sh bytecode …      the code of one function: the checks of its
#                                   shape and of its stack, and the rebuilding of
#                                   its statements
#   Scripts/fuzz.sh terminology …   the files `osatool terminology learn` reads:
#                                   a saved terminology file, a .sdef, a script
#                                   suite, an `aete` resource
#   Scripts/fuzz.sh containers …    the files that hold a script: a resource
#                                   fork, an AppleDouble file, a script inside
#                                   other data
#   Scripts/fuzz.sh sources …       the texts that a program draws: the lexers
#                                   of an AppleScript and of a JavaScript, and
#                                   the lines of the template tree
#
# Every other argument is given to libFuzzer as is (see `-help=1`).
#
# A run uses every CPU of the machine. A target fuzzes in several
# processes (`-fork` of libFuzzer), and the targets share the CPUs:
#
#   24 CPUs, one target      24 processes
#   24 CPUs, five targets     4 processes for each target
#
# JOBS is the number of processes of each target:
#
#   JOBS=4 Scripts/fuzz.sh containers    4 processes
#   JOBS=1 Scripts/fuzz.sh containers    one process, with no `-fork`
#
# A target also runs in one process with `-runs=…`, `-merge=…` or
# `-minimize_crash=…`: `-runs=0` runs each file of the corpus once, a
# quick check of a target. The script adds no `-fork` to a `-fork=…`,
# `-jobs=…` or `-workers=…` of the caller.
#
# A fuzzer first reads its whole corpus, in one process, and it looks at
# `-max_total_time` only after that. For a large corpus this takes some
# minutes, so a short run of the five targets lasts that long: `merge`
# makes the corpora small again.
#
# A process of `-fork` works for five minutes at most, then another one
# takes its place. So memory that the tool loses a little at each input
# never reaches the limit (see MEMORY below). A run of some hours with
# JOBS=1 finds such a loss, and so does `leaks` (see INTERNALS.md).
#
# When the five targets run together, each line of a fuzzer starts with
# the name of its target.
#
# A fuzzer saves the input of a finding in the folder `artifacts` of
# its target, and it goes on (`-ignore_crashes=1 -ignore_timeouts=1
# -ignore_ooms=1`). libFuzzer does that only with `-fork`: a fuzzer in
# one process stops at its first finding. At the end of a run the script
# lists the files that the run wrote there, for each target:
#
#   containers: 2 files written to .build/fuzz/artifacts/containers:
#       .build/fuzz/artifacts/containers/crash-…
#       .build/fuzz/artifacts/containers/timeout-…
#
# One fault of the tool can give many files, one for each input that
# reaches it. The script prints the first 20 names of a target, and the
# number of the others.
#
# The status of the script is 0 when the run wrote no file, and 1 when
# it wrote one. When one target runs and its fuzzer ends with another
# status than 0, this is the status of the script.
#
# Ctrl-C stops the script, and the script stops every fuzzer with all
# the processes that it started. It lists the files too, and its status
# is then 130.
#
# A saved input is run by one target. With no target word, the folder of
# the file tells it: a file of `artifacts/containers` is run by
# `containers`. A file of another folder is run by `scripts`.
#
# Everything that a run makes is in one tree, .build/fuzz by default:
#
#   swiftpm                 the build of the fuzzers
#   corpus/<target>         the inputs that libFuzzer keeps between runs
#   artifacts/<target>      the inputs that crash, hang or use too much
#                           memory
#   logs                    what libFuzzer printed during a `merge`
#   coverage                the build and the report of `coverage`
#
# OSATOOL_FUZZ_DIR names another tree:
#
#   OSATOOL_FUZZ_DIR=~/fuzz/osatool Scripts/fuzz.sh
#
# `make distclean` removes .build, and the tree with it. A tree outside
# the project stays. It is also one folder to copy to another machine,
# without `swiftpm`.
#
# `merge` makes the corpora small again. A run adds thousands of files
# to a corpus in an hour, and most of them reach nothing that another
# file does not reach. For each target, the script copies the seeds into
# a new folder, libFuzzer adds the files of the corpus that reach
# something more (`-merge=1`), and the new folder takes the place of the
# corpus. The other files are deleted. The seeds are the files of the
# project as they are now: a run never replaces a seed of a corpus. A
# target word after `merge` chooses one corpus.
#
#   scripts: 7508 files, 8003 before
#
# With a folder after the word, `merge` takes the corpora of another
# tree, for example a copy of the tree of another machine: the files
# that reach something more are added to the corpora of this tree. The
# other tree is not changed. The folder is a tree, or its folder
# `corpus`.
#
#   scripts: 152 of the 9120 files of /Users/me/fuzz/other/corpus/scripts added
#
# `coverage` shows the code that no input reaches. A fuzzer prints only
# a number of branches (`cov`). The script builds the fuzzers a second
# time, with the counters of llvm-cov, runs each file of each corpus
# once, and writes a report in the folder `coverage` of the tree:
#
#   report/files.txt   the lines and the functions of each source file
#   report/unrun.txt   each group of ten lines or more that was never
#                      run, the longest first
#   report/sources     each source file, with the count of each line
#
# The report is for the corpora of the five targets together. With a
# target word after `coverage`, it is for this target.
#
# Seeds are copied into the corpus at every start, so a new test file is
# fuzzed too: the sample scripts, the compiled probes and the scripts with
# comments of Tests/testdata, for bytecode the code of each function of
# the first two, for terminology some small files made here and the old
# dictionary of Tests/testdata, for containers the forks of Tests/testdata
# with some files made here, and for sources the source texts of
# Tests/testdata.
#
# libFuzzer is not part of Xcode's Swift. A swift.org toolchain is needed
# (for example one installed with swiftly).
#
# Set SANITIZE=fuzzer,address to also check memory errors (slower). A
# process may then use 16 GB of memory, and not 2 GB: see MEMORY below.

set -eu
cd "$(dirname "$0")/.."

# Swift chooses the order of the elements of a Set and of a Dictionary
# again in each process. Code that goes over such a collection then
# takes its branches in another order, so one input does not always
# reach the same branches: two counts of one corpus differ, and two
# merges of the same files do not keep the same ones. With this
# variable the order is the same in every process.
export SWIFT_DETERMINISTIC_HASHING=1

# Prints a folder that the caller names: `~/` is the home folder, and a
# `/` at the end goes. With a space in the name of its corpus, a fuzzer
# in `-fork` mode reads no input of the corpus, and it keeps none.
folder() {
    name=$1
    case "$name" in
        "~/"*) name="$HOME/${name#??}" ;;
    esac
    case "$name" in
        ?*/) name=${name%/} ;;
    esac
    case "$name" in
        *[[:space:]]*)
            echo "error: the name of the folder has a space: $name" >&2
            exit 1
            ;;
    esac
    printf '%s\n' "$name"
}

# The tree of the fuzzers: see OSATOOL_FUZZ_DIR above.
TREE=$(folder "${OSATOOL_FUZZ_DIR:-.build/fuzz}")

# The first word can ask for another work than fuzzing.
MODE=fuzz
case "${1:-}" in
    merge | coverage)
        MODE=$1
        shift
        ;;
esac

# `merge` can take the corpora of another tree: the word after it, when
# it is no target. It names the tree, or its folder `corpus`.
FROM=""
if [ "$MODE" = merge ] && [ $# -gt 0 ]; then
    case "$1" in
        scripts | bytecode | terminology | containers | sources) ;;
        *)
            FROM=$(folder "$1")
            shift
            if [ -d "$FROM/corpus" ]; then
                FROM="$FROM/corpus"
            fi
            if [ ! -d "$FROM" ]; then
                echo "error: no folder $FROM" >&2
                exit 1
            fi
            ;;
    esac
fi

ALL_TARGETS="scripts bytecode terminology containers sources"
TARGETS=$ALL_TARGETS
case "${1:-}" in
    scripts | bytecode | terminology | containers | sources)
        TARGETS=$1
        shift
        ;;
esac
if [ "$MODE" != fuzz ] && [ $# -gt 0 ]; then
    echo "error: \`$MODE\` takes a target and nothing more, not: $1" >&2
    exit 1
fi

# With a file argument, libFuzzer only runs that file. A saved input is
# in the folder of its target.
INPUT=""
for argument in "$@"; do
    if [ -f "$argument" ]; then
        INPUT=$argument
    fi
done
if [ -n "$INPUT" ] && [ "$TARGETS" = "$ALL_TARGETS" ]; then
    FOLDER=$(basename "$(dirname "$INPUT")")
    case "$FOLDER" in
        bytecode | terminology | containers | sources) TARGETS=$FOLDER ;;
        *) TARGETS=scripts ;;
    esac
fi

SANITIZE="${SANITIZE:-fuzzer}"
# The memory that a run may use, in megabytes. The address sanitizer
# keeps the memory that the program frees, to find a later use of it: one
# pass over the corpus of scripts then uses 4.6 GB, and 170 MB without
# it. So a run with the sanitizer may use more. One allocation of 2 GB
# still stops it, as it stops a run without the sanitizer. The limit is
# for each process. MEMORY is one flag or two: it is written without
# quotes where it is used.
case "$SANITIZE" in
    *address*) MEMORY="-rss_limit_mb=16384 -malloc_limit_mb=2048" ;;
    *) MEMORY="-rss_limit_mb=2048" ;;
esac
BUILD="$TREE/swiftpm"
# `coverage` has a build of its own, with the counters of llvm-cov.
# PROFILE is some flags or none: it is written without quotes where it
# is used.
COVERAGE="$TREE/coverage"
PROFILE=""
if [ "$MODE" = coverage ]; then
    BUILD="$COVERAGE/swiftpm"
    PROFILE="-Xswiftc -profile-generate -Xswiftc -profile-coverage-mapping"
fi

# Sets what belongs to one target.
settings() {
    case "$1" in
        scripts) MAX_LEN=65536 ;;
        bytecode) MAX_LEN=4096 ;;
        terminology) MAX_LEN=16384 ;;
        containers) MAX_LEN=16384 ;;
        sources) MAX_LEN=16384 ;;
    esac
    PRODUCT="osatool-fuzz-$1"
    DICTIONARY="Fuzz/$1.dict"
    FUZZER="$BUILD/release/$PRODUCT"
    CORPUS="$TREE/corpus/$1"
    # libFuzzer puts this text in front of the name of a saved input.
    PREFIX="$TREE/artifacts/$1/"
}

for target in $ALL_TARGETS; do
    mkdir -p "$TREE/corpus/$target" "$TREE/artifacts/$target"
done

# Every target is built before one of them runs: two builds at the same
# time would wait for each other.
for target in $TARGETS; do
    settings "$target"
    OSATOOL_FUZZ=1 swift build -c release --product "$PRODUCT" --scratch-path "$BUILD" \
        -Xswiftc "-sanitize=$SANITIZE" -Xswiftc -g $PROFILE
done

# No corpus is needed to run one saved input again.
if [ -n "$INPUT" ]; then
    settings "$TARGETS"
    exec "$FUZZER" -timeout=10 $MEMORY "$@"
fi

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

# A number of four bytes, the high byte first.
number() {
    printf "\\$(printf '%03o' $(($1 >> 24 & 255)))\\$(printf '%03o' $(($1 >> 16 & 255)))\\$(printf '%03o' $(($1 >> 8 & 255)))\\$(printf '%03o' $(($1 & 255)))"
}

# The tool itself makes the seeds of two targets.
case " $TARGETS " in
    *" bytecode "* | *" terminology "*) swift build --product osatool ;;
esac

# Each function below copies the seeds of one target into its corpus.
# `settings` has chosen the target.

seeds_scripts() {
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
}

seeds_bytecode() {
    # The code of each function of the sample scripts and of the probes,
    # after one byte for the number of its variables. The listing in JSON
    # has the bytes of each instruction, in hexadecimal.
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
}

seeds_containers() {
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
}

seeds_sources() {
    # The source texts of the tests, in both languages. The name of a
    # seed starts with the name of the folder of its file.
    for file in Tests/testdata/*.applescript Tests/testdata/*/*.applescript Tests/testdata/*/*.js; do
        seed "$file" "$(basename "$(dirname "$file")")-$(basename "$file")"
    done
}

seeds_terminology() {
    # Small files of each kind, and what the tool itself writes from them.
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
    # A saved file with the icon of an old application.
    "$TOOL" terminology learn --output "$WORK/seed-store-icon.json" Tests/testdata/aete/Thing.rsrc > /dev/null
    plutil -convert binary1 -o "$WORK/seed-binary.scriptSuite" "$WORK/seed.scriptSuite"
    plutil -convert xml1 -o "$WORK/seed-xml.scriptTerminology" "$WORK/seed.scriptTerminology"
    for file in "$WORK"/seed*; do
        seed "$file" "$(basename "$file")"
    done
    rm -r "$WORK"
    # An old application: a resource file with `aete` resources and an icon.
    seed Tests/testdata/aete/Thing.rsrc seed-old-application.rsrc
}

# The number of processes of each target: the targets share the CPUs.
COUNT=$(($(echo "$TARGETS" | wc -w)))
JOBS="${JOBS:-$(($(sysctl -n hw.ncpu) / COUNT))}"
PROCESSES="-fork=$JOBS"
if [ "$JOBS" -le 1 ]; then
    PROCESSES=""
fi
for argument in "$@"; do
    case "$argument" in
        -fork=* | -jobs=* | -workers=* | -runs=* | -merge=* | -minimize_crash=*) PROCESSES="" ;;
    esac
done

# A fuzzer goes on after a finding: the script lists the saved inputs at
# the end. These flags come before the ones of the caller, and the last
# one of a kind is the one that libFuzzer uses.
AFTER_FINDING="-ignore_crashes=1 -ignore_timeouts=1 -ignore_ooms=1"
# The names of saved inputs that are printed for one target.
LISTED=20

# `merge` with no other tree makes each corpus again in a new folder,
# beside the corpus. The seeds come first, so they keep their names.
for target in $TARGETS; do
    settings "$target"
    if [ "$MODE" = merge ] && [ -z "$FROM" ]; then
        CORPUS="$CORPUS.merging"
        rm -rf "$CORPUS"
        mkdir "$CORPUS"
    fi
    "seeds_$target"
done

# The fuzzers run in the background, and the script waits for them. Each
# one has a process group of its own (`set -m`): the script can then
# stop a fuzzer with every process that it started. Ctrl-C alone does
# not always do that. With `-fork` on macOS, a fuzzer ignores the signal
# of Ctrl-C while one of its processes runs, and a fuzzer that is still
# reading its corpus goes on.
#
# With several targets, each line of a fuzzer is printed after the name
# of its target: the fuzzer writes into a named pipe, and `awk` reads it.
RUN=$(mktemp -d)
PIDS=""
STOPPED=""
FAILED=""

# Runs the fuzzer of the target that `settings` chose, in the place of
# the shell that calls it.
fuzzer() {
    exec "$FUZZER" \
        -dict="$DICTIONARY" \
        -artifact_prefix="$PREFIX" \
        -max_len="$MAX_LEN" \
        -timeout=10 \
        $MEMORY \
        $PROCESSES \
        $AFTER_FINDING \
        "$@" \
        "$CORPUS" < /dev/null
}

# Stops every fuzzer that still runs, with all its processes: the number
# of a fuzzer is also the number of its process group.
stop_fuzzers() {
    for group in $PIDS; do
        kill -TERM "-$group" 2> /dev/null || true
    done
}

interrupted() {
    STOPPED=yes
    stop_fuzzers
}

trap 'stop_fuzzers; rm -rf "$RUN"' EXIT
trap interrupted INT TERM HUP

# A saved input that is newer than this file was written by this run.
touch "$RUN/start"

# Prints what the work found: the files that it wrote into `artifacts`.
# A fuzzer goes on after a finding, so its status does not tell it.
WRITTEN=0
written() {
    for target in $TARGETS; do
        find "$TREE/artifacts/$target" -type f -newer "$RUN/start" | sort > "$RUN/written"
        count=$(($(wc -l < "$RUN/written")))
        if [ "$count" -eq 0 ]; then
            continue
        fi
        WRITTEN=$((WRITTEN + count))
        if [ "$count" -eq 1 ]; then
            echo "$target: 1 file written to $TREE/artifacts/$target:"
        else
            echo "$target: $count files written to $TREE/artifacts/$target:"
        fi
        head -n "$LISTED" "$RUN/written" | sed 's/^/    /'
        if [ "$count" -gt "$LISTED" ]; then
            echo "    and $((count - LISTED)) more"
        fi
    done
    if [ "$WRITTEN" -eq 0 ]; then
        echo "No file was written to $TREE/artifacts."
    fi
}

# Waits for what runs in the background. The status is 1 when one of
# them failed. A signal for the script ends a `wait` before its process
# has ended, so the last `wait` is for all of them.
finish() {
    failed=0
    for pid in $PIDS; do
        wait "$pid" || failed=1
    done
    wait || true
    PIDS=""
    return "$failed"
}

# Ends `merge` and `coverage`: the saved inputs, then the status.
done_with() {
    written
    if [ -n "$STOPPED" ]; then
        exit 130
    fi
    if [ "$1" -ne 0 ] || [ "$WRITTEN" -gt 0 ]; then
        exit 1
    fi
    exit 0
}

# The number of files of a folder.
files() {
    echo $(($(find "$1" -type f | wc -l)))
}

# Merges the corpus of one target: see `merge` at the top of this file.
# libFuzzer runs each file once, and it adds to its first folder the
# files of the second one that reach something more. What it prints goes
# to a file of the folder `logs`. A file that crashes the tool, or that
# takes too long, is not added: libFuzzer saves it as a finding.
merge_target() {
    settings "$1"
    log="$TREE/logs/merge-$1.log"
    if [ -n "$FROM" ]; then
        source="$FROM/$1"
        into=$CORPUS
        if [ ! -d "$source" ]; then
            echo "$1: no folder $source"
            return 0
        fi
    else
        source=$CORPUS
        into="$CORPUS.merging"
    fi
    before=$(files "$into")
    all=$(files "$source")
    if ! "$FUZZER" -merge=1 -artifact_prefix="$PREFIX" -max_len="$MAX_LEN" -timeout=10 $MEMORY \
        "$into" "$source" > "$log" 2>&1 < /dev/null; then
        echo "$1: the merge failed: see $log" >&2
        return 1
    fi
    if [ -n "$FROM" ]; then
        echo "$1: $(($(files "$into") - before)) of the $all files of $source added"
        return 0
    fi
    # The new folder takes the place of the corpus. A signal does not
    # stop this step.
    trap '' INT TERM HUP
    mv "$source" "$source.old"
    mv "$into" "$source"
    rm -rf "$source.old"
    echo "$1: $(files "$source") files, $all before"
}

if [ "$MODE" = merge ]; then
    mkdir -p "$TREE/logs"
    set -m
    for target in $TARGETS; do
        merge_target "$target" &
        PIDS="$PIDS $!"
    done
    set +m
    FOUND=0
    finish || FOUND=1
    # The new folder of a merge that failed or that was stopped.
    for target in $TARGETS; do
        settings "$target"
        rm -rf "$CORPUS.merging"
    done
    done_with "$FOUND"
fi

# Runs a tool of LLVM: the one of the PATH, which belongs to the
# toolchain that built the fuzzers, or the one of Xcode.
llvm() {
    tool=$1
    shift
    if command -v "$tool" > /dev/null 2>&1; then
        "$tool" "$@"
    else
        xcrun "$tool" "$@"
    fi
}

# Runs each file of the corpus of one target once, with the build that
# counts the lines: see `coverage` at the top of this file. The process
# writes its counts to a file of `coverage/profiles` when it ends. It is
# slower than a fuzzer, so a file has more time.
cover_target() {
    settings "$1"
    log="$COVERAGE/logs/$1.log"
    if ! LLVM_PROFILE_FILE="$COVERAGE/profiles/$1.%p.profraw" "$FUZZER" -runs=0 \
        -artifact_prefix="$PREFIX" -max_len="$MAX_LEN" -timeout=60 $MEMORY \
        "$CORPUS" > "$log" 2>&1 < /dev/null; then
        echo "$1: the run failed: see $log" >&2
        return 1
    fi
}

# Writes the report from the counts of the targets, and prints the
# lines and the functions of each part of Sources.
coverage_report() {
    report="$COVERAGE/report"
    llvm llvm-profdata merge -sparse "$COVERAGE/profiles" -o "$COVERAGE/all.profdata"
    # llvm-cov takes one program, and each other one after `-object`.
    # The name of the tree has no space, so the list needs no quotes.
    programs=""
    for target in $TARGETS; do
        settings "$target"
        programs="$programs${programs:+ -object }$FUZZER"
    done

    llvm llvm-cov report $programs -instr-profile "$COVERAGE/all.profdata" "$PWD/Sources" > "$report/files.txt"

    # llvm-cov prints the files one after the other. Each one starts with
    # a line that is its path and a colon. A line of code starts with its
    # number and its count, each one before a `|`. The count is 0 for
    # every line of a part that was never run. Without the flag, llvm-cov
    # prints a line a second time for each closure that the line holds.
    llvm llvm-cov show $programs -instr-profile "$COVERAGE/all.profdata" -use-color=false -show-instantiations=false "$PWD/Sources" | awk -F '|' -v root="$PWD/Sources/" -v out="$report/sources/" -v groups="$RUN/unrun" '
        function group() {
            if (count >= 10) printf "%6d  %s:%d-%d\n", count, path, first, first + count - 1 > groups
            count = 0
        }
        /^\/.*:$/ {
            group()
            if (name) close(name)
            path = substr($0, 1, length($0) - 1)
            if (index(path, root) == 1) path = substr(path, length(root) + 1)
            name = out path ".txt"
            parent = name
            sub(/\/[^\/]*$/, "", parent)
            system("mkdir -p \"" parent "\"")
            next
        }
        !name { next }
        { print > name }
        $1 ~ /^ *[0-9]+$/ && $2 ~ /^ *0$/ {
            if (!count) first = $1 + 0
            count++
            next
        }
        { group() }
        END { group() }
    '
    touch "$RUN/unrun"
    sort -rn "$RUN/unrun" > "$report/unrun.txt"

    # A part is a folder of Sources.
    awk '
        function row(name, all, lost, defined, unused) {
            printf "%-16s %8d %8d %7.1f%% %11d %8d\n", name, all, all - lost, all ? 100 * (all - lost) / all : 0, defined, defined - unused
        }
        $1 ~ /\.swift$/ {
            part = $1
            sub(/\/.*/, "", part)
            if (!(part in lines)) parts[++count] = part
            lines[part] += $8; missed[part] += $9; functions[part] += $5; absent[part] += $6
        }
        END {
            for (i = 2; i <= count; i++) {
                part = parts[i]
                for (j = i - 1; j >= 1 && parts[j] > part; j--) parts[j + 1] = parts[j]
                parts[j + 1] = part
            }
            printf "%-16s %8s %8s %8s %11s %8s\n", "Sources", "Lines", "Run", "", "Functions", "Run"
            for (i = 1; i <= count; i++) {
                part = parts[i]
                row(part, lines[part], missed[part], functions[part], absent[part])
                all += lines[part]; lost += missed[part]; defined += functions[part]; unused += absent[part]
            }
            row("All", all, lost, defined, unused)
        }
    ' "$report/files.txt"
    echo "The report is in $report: files.txt, unrun.txt and the folder sources."
}

if [ "$MODE" = coverage ]; then
    rm -rf "$COVERAGE/profiles" "$COVERAGE/report" "$COVERAGE/all.profdata"
    mkdir -p "$COVERAGE/profiles" "$COVERAGE/report/sources" "$COVERAGE/logs"
    set -m
    for target in $TARGETS; do
        cover_target "$target" &
        PIDS="$PIDS $!"
    done
    set +m
    FOUND=0
    finish || FOUND=1
    # With no counts of a target, the report would show its code as
    # never run.
    if [ "$FOUND" -eq 0 ] && [ -z "$STOPPED" ]; then
        coverage_report
    fi
    done_with "$FOUND"
fi

set -m
for target in $TARGETS; do
    settings "$target"
    if [ "$COUNT" -eq 1 ]; then
        fuzzer "$@" &
    else
        mkfifo "$RUN/$target"
        awk -v name="$target:" '{ printf "%-13s%s\n", name, $0; fflush() }' < "$RUN/$target" &
        fuzzer "$@" > "$RUN/$target" 2>&1 &
    fi
    PIDS="$PIDS $!"
done
set +m

# The status of each fuzzer, in the order of the targets. libFuzzer ends
# with 72 when it is interrupted: this is no finding. A signal for the
# script ends `wait` before the fuzzer has ended, with a status above
# 128. The fuzzer was then told to stop, and it is waited for again.
FOUND=0
set -- $PIDS
for target in $TARGETS; do
    pid=$1
    shift
    code=0
    wait "$pid" || code=$?
    if [ -n "$STOPPED" ] && [ "$code" -gt 128 ]; then
        code=0
        wait "$pid" || code=$?
    fi
    if [ -n "$STOPPED" ] && [ "$code" -ge 127 ]; then
        code=72
    fi
    if [ "$code" -ne 0 ] && [ "$code" -ne 72 ]; then
        FOUND=$code
        FAILED="$FAILED $target:$code"
    fi
done
PIDS=""
# The last lines of the fuzzers are printed before the script says more.
wait || true

# What the run found.
for entry in $FAILED; do
    echo "${entry%:*}: the fuzzer ended with the status ${entry#*:}"
done
written

if [ -n "$STOPPED" ]; then
    exit 130
fi
# One target: the status of its fuzzer, when it is not 0.
if [ "$COUNT" -eq 1 ] && [ "$FOUND" -ne 0 ]; then
    exit "$FOUND"
fi
if [ "$FOUND" -ne 0 ] || [ "$WRITTEN" -gt 0 ]; then
    exit 1
fi
exit 0
