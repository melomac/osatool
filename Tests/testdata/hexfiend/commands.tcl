# Runs a Hex Fiend template with tclsh, for the tests:
#
#     tclsh commands.tcl template.tcl file
#
# Hex Fiend gives a template the commands that read the open file and
# that add sections and entries to a tree. This file gives tclsh
# commands with the same names, and prints the tree:
#
#     > label          a section starts; what it holds is indented
#     = value          the value of the section
#     label: value     an entry
#
# The last line has four numbers:
#
#     *** entries=120 gaps=0 overlaps=0 open=0
#
#     entries     the entries of the tree
#     gaps        bytes of the file that no entry shows
#     overlaps    bytes of the file that two entries show
#     open        sections that the template did not close
#
# The commands follow the source of Hex Fiend 2.18
# (app/sources/HFTclTemplateController.m and HFTemplateController.m):
#
#   * a length of 0 is an error;
#   * a read past the end of the file is an error;
#   * a real number is shown with 9 digits (float) or 17 (double), and
#     no digit that is not needed;
#   * a label or a value must be valid UTF-8. The Tcl of the system
#     (8.5) keeps a NUL, and each half of a character above U+FFFF, in
#     a form that is not UTF-8. Hex Fiend then shows nothing, so a
#     template must not give such a text;
#   * an error that the template does not catch replaces the tree.
#
# Only the commands that the template of this project uses are here,
# and a few that are as simple. With another command, tclsh stops with
# "invalid command name": add the command here, from the source of
# Hex Fiend.

if {[llength $argv] != 2} {
    puts stderr "usage: tclsh commands.tcl template file"
    exit 2
}

fconfigure stdout -encoding utf-8

namespace eval hf {
    # The bytes of the file, and the place of the next read.
    variable data ""
    variable position 0
    variable big_endian 0
    # The number of open sections.
    variable level 0
    variable entries 0
    # The offset and the length of each entry that shows bytes.
    variable ranges {}
}

# Prints one line of the tree.
proc hf::line {text} {
    variable level
    puts "[string repeat "  " $level][string map [list "\n" "\\n" "\r" "\\r"] $text]"
}

# Returns a text that Hex Fiend can show.
proc hf::text {what value} {
    if {[regexp {[\u0000\ud800-\udfff]} $value]} {
        error "$what is not valid UTF-8 for Hex Fiend"
    }
    return $value
}

# Reads `count` bytes at the position.
proc hf::take {count what} {
    variable data
    variable position
    if {$position < 0 || $position + $count > [string length $data]} {
        error "Failed to read $what"
    }
    set bytes [string range $data $position [expr {$position + $count - 1}]]
    incr position $count
    return $bytes
}

# Checks a length. "eof" is what is left of the file.
proc hf::length {value} {
    variable data
    variable position
    if {$value eq "eof"} {
        return [expr {[string length $data] - $position}]
    }
    if {![string is integer -strict $value] || $value <= 0} {
        error "Length must be greater than 0, but was $value."
    }
    return $value
}

# Adds an entry. With a length, the entry shows bytes of the file.
proc hf::add {label value {length ""} {offset ""}} {
    variable entries
    variable ranges
    variable position
    incr entries
    if {$length ne ""} {
        lappend ranges [expr {$offset eq "" ? $position : $offset}] $length
    }
    line "[text "a label" $label]: [text "the value of \"$label\"" $value]"
}

# Reads a number. `arguments` is an optional label. An unsigned number
# also takes -hex, which changes only what Hex Fiend shows.
proc hf::number {name size big little arguments} {
    variable position
    variable big_endian
    set labels {}
    set hexadecimal 0
    foreach argument $arguments {
        if {$argument eq "-hex" && [string match "uint*" $name]} {
            set hexadecimal 1
        } elseif {[string index $argument 0] eq "-"} {
            error "Unknown option $argument"
        } else {
            lappend labels $argument
        }
    }
    if {[llength $labels] > 1} {
        error "wrong # args: should be \"$name ?label?\""
    }
    set offset $position
    binary scan [take $size "$name bytes"] [expr {$big_endian ? $big : $little}] value
    if {[llength $labels] == 1} {
        if {$hexadecimal} {
            set shown [format 0x%X $value]
        } elseif {$name eq "float" || $name eq "double"} {
            set shown [real $value [expr {$name eq "float" ? 9 : 17}]]
        } else {
            set shown $value
        }
        add [lindex $labels 0] $shown $size $offset
    }
    return $value
}

# Returns a real number as Hex Fiend shows it: with %.9g or %.17g, so
# 10000 and not 10000.0. Tcl cannot format a number that is not finite:
# C writes it in small letters.
proc hf::real {value digits} {
    if {[catch {format %.${digits}g $value} shown]} {
        return [string tolower $value]
    }
    return $shown
}

# The numbers: a name, a size, and the format of `binary scan` for the
# two orders of bytes.
foreach {name size big little} {
    uint8  1 cu cu    int8  1 c c
    uint16 2 Su su    int16 2 S s
    uint32 4 Iu iu    int32 4 I i
    uint64 8 Wu wu    int64 8 W w
    float  4 R  r     double 8 Q q
} {
    proc $name {args} "return \[hf::number $name $size $big $little \$args\]"
}

proc big_endian {} {
    set hf::big_endian 1
}

proc little_endian {} {
    set hf::big_endian 0
}

# bytes len ?label?: returns the bytes.
proc bytes {length args} {
    if {[llength $args] > 1} {
        error "wrong # args: should be \"bytes len ?label?\""
    }
    set count [hf::length $length]
    set offset $hf::position
    set data [hf::take $count "$count bytes"]
    if {[llength $args] == 1} {
        binary scan $data H* digits
        hf::add [lindex $args 0] "<$digits>" $count $offset
    }
    return $data
}

# entry label value ?length ?offset??: the position does not change.
proc entry {label value args} {
    if {[llength $args] > 2} {
        error "wrong # args: should be \"entry label value ?length ?offset??\""
    }
    foreach {length offset} $args break
    if {[llength $args] >= 1} {
        if {$length eq "eof"} {
            error "Length must be greater than 0, but was $length."
        }
        set length [hf::length $length]
    } else {
        set length ""
    }
    if {[llength $args] == 2} {
        if {![string is integer -strict $offset] || $offset < 0} {
            error "Offset must be >= 0, but was $offset"
        }
    } else {
        set offset ""
    }
    hf::add $label $value $length $offset
}

# section ?-collapsed? label ?body?
proc section {args} {
    if {[lindex $args 0] eq "-collapsed"} {
        set args [lrange $args 1 end]
    }
    if {[llength $args] < 1 || [llength $args] > 2} {
        error "wrong # args: should be \"section ?-collapsed? label ?body?\""
    }
    hf::line "> [hf::text "a label" [lindex $args 0]]"
    incr hf::level
    if {[llength $args] == 2} {
        set code [catch {uplevel 1 [lindex $args 1]} result]
        endsection
        if {$code == 1} {
            error $result
        }
    }
}

proc endsection {} {
    if {$hf::level == 0} {
        error "No active section."
    }
    incr hf::level -1
}

proc sectionvalue {value} {
    if {$hf::level == 0} {
        error "No active section."
    }
    hf::line "= [hf::text "the value of a section" $value]"
}

proc pos {} {
    return $hf::position
}

proc len {} {
    return [string length $hf::data]
}

proc end {} {
    return [expr {$hf::position >= [string length $hf::data]}]
}

# goto position: a negative position is counted from the end of the file.
proc goto {position} {
    if {$position < 0} {
        set position [expr {[string length $hf::data] + $position}]
    }
    set hf::position $position
}

proc move {count} {
    incr hf::position $count
}

proc hf_min_version_required {version} {
}

foreach {template path} $argv break
set input [open $path rb]
set hf::data [read $input]
close $input
unset input

if {[catch {source $template} message]} {
    # Hex Fiend shows this error in place of the tree.
    puts "*** failed: $message"
    exit 1
}

# Counts how many entries show each byte of the file.
array set shown {}
foreach {offset length} $hf::ranges {
    for {set index $offset} {$index < $offset + $length} {incr index} {
        incr shown($index)
    }
}
set gaps 0
set overlaps 0
for {set index 0} {$index < [len]} {incr index} {
    if {![info exists shown($index)]} {
        incr gaps
    } elseif {$shown($index) > 1} {
        incr overlaps
    }
}
puts "*** entries=$hf::entries gaps=$gaps overlaps=$overlaps open=$hf::level"
