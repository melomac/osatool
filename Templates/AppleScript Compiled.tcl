# Apple/AppleScript Compiled.tcl
#
# Copyright (c) Melomac 2026
# https://codeberg.org/melomac/osatool/
#
# A compiled AppleScript (.scpt), editable or run-only, and a compiled
# JavaScript for Automation script.
#
# The template reads the objects in the order and with the rules of
# the loader of the system.
#
# .types = ( com.apple.applescript.script, scpt );
# .min_version_required = 2.15;

hf_min_version_required 2.15

big_endian

# The loader stops at this number of references that do not match.
set REF_ERROR_LIMIT 6

# An object can be inside another object to this depth: the limit of osatool.
set MAX_NESTING 1024

# An object inside an object is four nested calls of this script.
catch {interp recursionlimit {} [expr {$MAX_NESTING * 4 + 200}]}

array set KIND {
    1 "nil"                2 "list"              3 "short integer"
    4 "value block"        6 "record"            7 "long integer"
    8 "real"               9 "boolean"          10 "code identifier"
   11 "user identifier"   12 "text"             13 "statement"
   14 "value block"       15 "data block"       16 "pointer block"
   17 "byte string"       18 "long data block"  19 "long byte string"
}

# The classes of a value block. Classes 21 to 32 are stored references.
# A `use` line is stored with them: 22 for the scripting additions, 24
# for a library or a framework, 25 for an application.
array set VALUE_CLASS {
    4 "list"                     15 "script"
   16 "function"                 17 "function"
   19 "it"                       20 "a reference to"
   21 "reference: property"      22 "reference: every"
   23 "reference: some"          24 "reference: index or name"
   25 "reference: key form"      27 "reference: range"
   32 "reference: middle"       123 "parameter"
  177 "Unicode text"
}

array set DATA_CLASS {
    0 "byte string"   2 "special value"   6 "integer"   8 "descriptor"
   11 "constant"     13 "raw data"      177 "Unicode text"
}

array set STATEMENT {
   79 "tell"       90 "if"         101 "get"     104 "script object"
  105 "handler"   106 "property"   107 "block"   108 "line"
  119 "using terms from"           120 "use"
}

# The names of the slots of a value block, by its class.
array set SLOTS {
    4   {1 count 2 items}
    15  {1 name 2 source 3 parent 4 table}
    16  {1 name 2 source 3 "positional parameters" 4 "labeled parameters" 5 variables 6 literals 7 code}
    17  {1 name 2 source 3 "positional parameters" 4 "labeled parameters" 5 variables 6 literals 7 code}
    20  {1 reference}
    21  {1 container 2 property}
    22  {1 container 2 class}
    23  {1 container 2 class}
    24  {1 container 2 class 3 "index or name"}
    25  {2 class 3 text 4 "key form"}
    27  {1 container 2 class 3 from 4 to}
    32  {1 container 2 class}
    123 {1 pattern 2 type 3 "default value"}
    177 {1 text}
}

# The names of the slots of a statement of the stored source, by its tag.
array set STATEMENT_SLOTS {
    104 {3 name 4 content}
    105 {3 "first line" 4 statements}
    106 {3 name 4 value}
    107 {3 items}
    108 {3 content 4 "comment as bytes" 5 "comment as UTF-16"}
    119 {3 statements 4 application}
    120 {3 name}
}

# known(ref): the objects that the loader remembers, each with a short description.
array set known {}
# text_of(ref): the characters of the texts that were read.
array set text_of {}
# A header that had not the expected reference: the next object uses it.
set pending ""
set ref_errors 0
set depth 0
set nesting 0

proc sec_open {label {collapsed 0}} {
    global depth
    if {$collapsed} {
        section -collapsed $label
    } else {
        section $label
    }
    incr depth
}

proc sec_close {} {
    global depth
    endsection
    incr depth -1
}

# A number with its name in a table: "15 (script)", or "15" with no name.
proc named {table key} {
    upvar #0 $table names
    if {[info exists names($key)]} {
        return "$key ($names($key))"
    }
    return $key
}

# Makes a text short enough for one line.
proc brief {text} {
    if {[string length $text] > 60} {
        set text "[string range $text 0 59]..."
    }
    return $text
}

# Bytes as characters: printable ASCII as it is, any other byte as \xNN.
proc printable {data} {
    binary scan $data cu* codes
    set out ""
    foreach code $codes {
        if {$code >= 0x20 && $code <= 0x7e} {
            append out [format %c $code]
        } else {
            append out [format {\x%02x} $code]
        }
    }
    return $out
}

# One character of a text. A character that hides text is shown as a
# placeholder, the one of osatool: <<U+000A>> with the two angle quotes.
# So is a character above U+FFFF, and a NUL: the Tcl of Hex Fiend (8.5)
# gives them in a form that is not UTF-8, and Hex Fiend then shows nothing.
proc show_char {code} {
    if {$code < 0x20 || ($code >= 0x7f && $code <= 0x9f)
        || ($code >= 0x202a && $code <= 0x202e) || ($code >= 0x2066 && $code <= 0x2069)
        || $code == 0x2028 || $code == 0x2029
        || $code == 0x200b || $code == 0x2060 || $code == 0xfeff
        || ($code >= 0xd800 && $code <= 0xdfff) || $code > 0xffff} {
        return [format "\u00abU+%04X\u00bb" $code]
    }
    return [format %c $code]
}

# A text with a placeholder for each character that hides text.
proc visible {text} {
    if {![regexp {[\u0000-\u001f\u007f-\u009f\u200b\u2028-\u202e\u2060\u2066-\u2069\ufeff\ud800-\udfff]} $text]} {
        return $text
    }
    set out ""
    foreach char [split $text ""] {
        scan $char %c code
        append out [show_char $code]
    }
    return $out
}

# UTF-16 big-endian text. An odd number of bytes cannot be UTF-16.
proc utf16be {data} {
    if {[string length $data] % 2 != 0} {
        return [printable $data]
    }
    binary scan $data Su* units
    set count [llength $units]
    set out ""
    for {set index 0} {$index < $count} {incr index} {
        set unit [lindex $units $index]
        if {$unit >= 0xd800 && $unit <= 0xdbff && $index + 1 < $count} {
            set low [lindex $units [expr {$index + 1}]]
            if {$low >= 0xdc00 && $low <= 0xdfff} {
                # Two units for one character above U+FFFF.
                set unit [expr {0x10000 + (($unit - 0xd800) << 10) + ($low - 0xdc00)}]
                incr index
            }
        }
        append out [show_char $unit]
    }
    return $out
}

proc macroman {data} {
    if {[catch {encoding convertfrom macRoman $data} text]} {
        return [printable $data]
    }
    return [visible $text]
}

# UTF-8 text. The Tcl of Hex Fiend does not read a character of four bytes.
proc utf8 {data} {
    binary scan $data cu* codes
    set count [llength $codes]
    set out ""
    set index 0
    while {$index < $count} {
        set lead [lindex $codes $index]
        if {$lead < 0x80} {
            set more 0
            set code $lead
        } elseif {$lead >= 0xc2 && $lead <= 0xdf} {
            set more 1
            set code [expr {$lead & 0x1f}]
        } elseif {$lead >= 0xe0 && $lead <= 0xef} {
            set more 2
            set code [expr {$lead & 0x0f}]
        } elseif {$lead >= 0xf0 && $lead <= 0xf4} {
            set more 3
            set code [expr {$lead & 0x07}]
        } else {
            set more -1
        }
        set valid [expr {$more >= 0 && $index + $more < $count}]
        for {set next 1} {$valid && $next <= $more} {incr next} {
            set byte [lindex $codes [expr {$index + $next}]]
            if {($byte & 0xc0) != 0x80} {
                set valid 0
            } else {
                set code [expr {($code << 6) | ($byte & 0x3f)}]
            }
        }
        if {!$valid} {
            # A byte that is not UTF-8.
            append out [format {\x%02x} $lead]
            incr index
            continue
        }
        append out [show_char $code]
        incr index [expr {$more + 1}]
    }
    return $out
}

# A four-character code as text: 'pnam', or a number when a byte is not printable.
proc code_text {number} {
    set text ""
    foreach shift {24 16 8 0} {
        set char [expr {($number >> $shift) & 0xff}]
        if {$char < 0x20 || $char > 0x7e} {
            return [format 0x%08x $number]
        }
        append text [format %c $char]
    }
    return "'$text'"
}

# Reads `count` bytes with an entry. Returns the bytes.
proc blob {count label} {
    if {$count == 0} {
        entry $label "(empty)"
        return ""
    }
    return [bytes $count $label]
}

# Reads `count` bytes with an entry that shows them as characters. Returns the bytes.
# The `ascii` command of Hex Fiend fails on a byte that is not ASCII.
proc chars {count label} {
    set offset [pos]
    set data [bytes $count]
    entry $label [printable $data] $count $offset
    return $data
}

# Reads a four-character code with an entry. Returns it as text.
proc code4 {label} {
    set offset [pos]
    set text [code_text [uint32]]
    entry $label $text 4 $offset
    return $text
}

# Reads a reference with an entry. Returns the reference.
proc read_ref {label} {
    global known
    set offset [pos]
    set ref [int16]
    set value "#$ref"
    if {$ref >= 0 && [info exists known($ref)]} {
        append value " (already loaded: $known($ref))"
    }
    entry $label $value 2 $offset
    return $ref
}

proc register {ref description} {
    global known
    if {$ref >= 0} {
        set known($ref) $description
    }
}

# Keeps the characters of a text, for the block that holds it.
proc remember_text {ref text} {
    global text_of
    if {$ref >= 0} {
        set text_of($ref) $text
    }
}

# Reads the five bytes in front of an object, with no entry.
proc read_header {} {
    set offset [pos]
    set kind [uint8]
    set ref [int16]
    set size [uint16]
    return [list $kind $ref $size $offset]
}

proc show_header {header} {
    foreach {kind ref size offset} $header break
    entry "Kind" [named KIND $kind] 1 $offset
    entry "Reference" $ref 2 [expr {$offset + 1}]
    # A short integer and a boolean have their value in place of a size.
    entry [expr {$kind == 3 || $kind == 9 ? "Value" : "Size"}] $size 2 [expr {$offset + 3}]
}

# Loads the object that has the reference `ref`, when the loader does not remember it.
# `hint` is "utf16" for a byte string that holds a text.
proc find {ref role {hint ""}} {
    global known
    if {$ref >= 0 && [info exists known($ref)]} {
        return
    }
    load_object $ref $role $hint
}

# Loads the next object of the file, which must have the reference `expected`.
proc load_object {expected role {hint ""}} {
    global pending ref_errors REF_ERROR_LIMIT
    if {$pending ne ""} {
        set header $pending
        set pending ""
    } else {
        set header [read_header]
    }
    foreach {kind ref size offset} $header break
    if {$ref != $expected} {
        entry $role "nil: the next object has the reference $ref, not $expected" 5 $offset
        set pending $header
        incr ref_errors
        if {$ref_errors >= $REF_ERROR_LIMIT} {
            error "mismatch of reference number $ref_errors: the loader stops"
        }
        return
    }
    load_body $header $role $hint
}

# Reads the references of a block, then loads the objects that are new.
# `names` gives a name to some slots. Returns the references.
proc load_refs {count first names {text_slot -1}} {
    array set name_of $names
    set labels {}
    set refs {}
    set hints {}
    if {$count > 0} {
        sec_open "References" 1
        sectionvalue $count
        for {set index 0} {$index < $count} {incr index} {
            set slot [expr {$first + $index}]
            set label "\[$slot\]"
            if {[info exists name_of($slot)]} {
                append label " $name_of($slot)"
            }
            lappend labels $label
            lappend hints [expr {$slot == $text_slot ? "utf16" : ""}]
            lappend refs [read_ref $label]
        }
        sec_close
    }
    foreach ref $refs label $labels hint $hints {
        find $ref $label $hint
    }
    return $refs
}

# The system counts the slots of a block in 16 bits, with a sign.
# Returns 0 for a block that the system reads as empty.
proc reference_count {size extra} {
    if {$size + $extra > 32767} {
        entry "Note" "the system reads this block as empty"
        return 0
    }
    return $size
}

proc load_body {header role {hint ""}} {
    global nesting MAX_NESTING KIND SLOTS STATEMENT_SLOTS text_of
    foreach {kind ref size offset} $header break
    incr nesting
    if {$nesting > $MAX_NESTING} {
        error "the objects are nested more than $MAX_NESTING deep"
    }
    sec_open $role
    show_header $header
    set title [expr {[info exists KIND($kind)] ? "$KIND($kind) #$ref" : "kind $kind #$ref"}]
    set detail ""
    switch -- $kind {
        1 {
            if {$size != 0} {
                error "the size of nil must be zero"
            }
        }
        2 {
            set detail [load_list $header]
        }
        3 {
            set detail [expr {$size > 32767 ? $size - 65536 : $size}]
        }
        4 - 14 {
            set class [uint8]
            entry "Class" [named VALUE_CLASS $class] 1 [expr {[pos] - 1}]
            set detail "class [named VALUE_CLASS $class]"
            sectionvalue "$title: $detail"
            register $ref "$title, $detail"
            set names [expr {[info exists SLOTS($class)] ? $SLOTS($class) : ""}]
            set refs [load_refs [reference_count $size 1] 1 $names [expr {$class == 177 ? 1 : -1}]]
            # A text of the script: the characters are in the object of slot 1.
            if {$class == 177 && [llength $refs] > 0 && [info exists text_of([lindex $refs 0])]} {
                append detail ": \"[brief $text_of([lindex $refs 0])]\""
            }
        }
        6 {
            set detail [load_record $header]
        }
        7 {
            if {$size != 4} {
                error "the size of a long integer must be 4"
            }
            set detail [int32 "Value"]
        }
        8 {
            if {$size != 8} {
                error "the size of a real must be 8"
            }
            set detail [double "Value"]
            register $ref "$title: $detail"
        }
        9 {
            # The system reads the low byte only.
            set detail [expr {($size & 0xff) != 0 ? "true" : "false"}]
        }
        10 {
            set detail [load_code_identifier $size]
        }
        11 {
            set detail [load_user_identifier $size]
        }
        12 {
            set text [load_text $size]
            remember_text $ref $text
            set detail "\"[brief $text]\""
            register $ref "$title: $detail"
        }
        13 {
            set tag [uint8]
            entry "Tag" [named STATEMENT $tag] 1 [expr {[pos] - 1}]
            set type [uint16 "Type"]
            set start [uint16 "Start"]
            set end [uint16 "End"]
            set detail "tag [named STATEMENT $tag], type $type, code $start to $end"
            sectionvalue "$title: $detail"
            register $ref "$title, tag [named STATEMENT $tag]"
            set names [expr {[info exists STATEMENT_SLOTS($tag)] ? $STATEMENT_SLOTS($tag) : ""}]
            load_refs [reference_count $size 3] 3 $names
        }
        15 {
            set detail [load_data $ref $size 0]
            register $ref "$title: $detail"
        }
        16 {
            set detail "$size references"
            sectionvalue "$title: $detail"
            register $ref $title
            load_refs [reference_count $size 0] 0 ""
        }
        17 {
            set detail [byte_string $ref $size $hint]
            register $ref "$title: $detail"
        }
        18 {
            set detail [load_data $ref 0 1]
            register $ref "$title: $detail"
        }
        19 {
            set detail [byte_string $ref [uint32 "Long size"] $hint]
            register $ref "$title: $detail"
        }
        default {
            error "unknown kind of object $kind"
        }
    }
    if {$detail ne ""} {
        sectionvalue "$title: $detail"
    } else {
        sectionvalue $title
    }
    sec_close
    incr nesting -1
}

# A byte string: a name, an old text, bytecode, or the UTF-16 bytes of a text.
proc byte_string {ref count hint} {
    set data [blob $count "Bytes"]
    if {$hint eq "utf16"} {
        set text [utf16be $data]
        remember_text $ref $text
        entry "Bytes as UTF-16" $text
        return "\"[brief $text]\""
    }
    if {$count > 0 && [regexp {^[\x20-\x7e]+$} $data]} {
        return "\"[brief $data]\""
    }
    return "$count bytes"
}

# A list is a chain of cells. Each cell is an object: [head][tail].
proc load_list {header} {
    global known
    foreach {kind ref size offset} $header break
    if {$size == 0} {
        return "empty"
    }
    if {$size != 2} {
        error "unknown type of list $size"
    }
    set count 0
    while {1} {
        register $ref "list #$ref"
        sec_open "cell $count"
        if {$count > 0} {
            show_header $header
        }
        incr count
        set head [read_ref "Head"]
        set tail [read_ref "Tail"]
        find $head "head"
        if {$tail >= 0 && [info exists known($tail)]} {
            sec_close
            break
        }
        set header [read_header]
        foreach {kind ref size offset} $header break
        if {$kind != 2} {
            load_body $header "tail"
            sec_close
            break
        }
        if {$size != 2} {
            if {$size != 0} {
                error "the size of the tail of a list must be zero"
            }
            entry "tail" "list #$ref: empty" 5 $offset
            sec_close
            break
        }
        sec_close
    }
    return "$count [expr {$count == 1 ? "cell" : "cells"}]"
}

# A record is a chain of bindings. Each binding is an object: [key][value][next].
proc load_record {header} {
    global known
    foreach {kind ref size offset} $header break
    if {$size == 0} {
        return "empty"
    }
    if {$size != 3} {
        error "unknown type of record $size"
    }
    set count 0
    while {1} {
        register $ref "record #$ref"
        sec_open "binding $count"
        if {$count > 0} {
            show_header $header
        }
        incr count
        set key [read_ref "Key"]
        set value [read_ref "Value"]
        set next [read_ref "Next"]
        find $key "key"
        find $value "value"
        if {$next >= 0 && [info exists known($next)]} {
            sec_close
            break
        }
        set header [read_header]
        foreach {kind ref size offset} $header break
        if {$kind != 6} {
            load_body $header "next"
            sec_close
            break
        }
        if {$size != 3} {
            if {$size != 0} {
                error "the size of the end of a record must be zero"
            }
            entry "next" "record #$ref: empty" 5 $offset
            sec_close
            break
        }
        sec_close
    }
    return "$count [expr {$count == 1 ? "binding" : "bindings"}]"
}

# A word of a dictionary: one code, two codes, or the six codes of an event.
proc load_code_identifier {size} {
    set form [uint8 "Form"]
    switch -- $form {
        11 {
            if {$size != 8} {
                error "the size of a code identifier is $size, not 8"
            }
            set class [code4 "Class"]
            return "$class [code4 "Member"]"
        }
        10 - 47 {
            if {$size != 4} {
                error "the size of a code identifier is $size, not 4"
            }
            return [code4 "Code"]
        }
        46 {
            if {$size != 24} {
                error "the size of an event identifier is $size, not 24"
            }
            set class [code4 "Event class"]
            set id [code4 "Event identifier"]
            # The file stores the six fields in the order 1 2 3 4 6 5.
            foreach field {3 4 6 5} {
                code4 "Field $field"
            }
            return "event $class $id"
        }
        default {
            error "unknown form of code identifier $form"
        }
    }
}

# A name of the script: [48][length][key][length][value].
# The key is the name in lower case. The system knows the name by its key.
proc load_user_identifier {size} {
    set marker [uint8 "Marker"]
    if {$marker != 48} {
        error "the marker of a user identifier is $marker, not 48"
    }
    set key_length [uint16 "Key length"]
    if {$key_length >= 0x100} {
        error "the key of a user identifier is too long"
    }
    set key_bytes [blob $key_length "Key"]
    set key [utf8 $key_bytes]
    set value_length [uint16 "Value length"]
    if {$value_length >= 0x100} {
        error "the value of a user identifier is too long"
    }
    set value_bytes [blob $value_length "Value"]
    set value [utf8 $value_bytes]
    if {$key_length + $value_length + 4 != $size} {
        error "the size of a user identifier is $size, not [expr {$key_length + $value_length + 4}]"
    }
    if {$value_length == 0} {
        return [brief $key]
    }
    # The system changes the ASCII letters only. A full change of case is accepted too.
    set ascii_lower [string map {
        A a B b C c D d E e F f G g H h I i J j K k L l M m
        N n O o P p Q q R r S s T t U u V v W w X x Y y Z z
    } $value_bytes]
    set full_lower [string tolower [encoding convertfrom utf-8 $value_bytes]]
    if {$key_bytes ne $ascii_lower && [encoding convertfrom utf-8 $key_bytes] ne $full_lower} {
        entry "Note" "the name that is shown is not the name that the system uses"
        return "[brief $value], known to the system as [brief $key]"
    }
    return [brief $value]
}

# A text as bytes: [length][text][length][style table].
# The bytes are MacRoman. The style table is a count, then 20 bytes for each style.
# A text of the script in UTF-16 is not stored here: it is a value block of class 177.
proc load_text {size} {
    set text_length [uint16 "Text length"]
    set data [blob $text_length "Text"]
    set style_length [uint16 "Style length"]
    if {$text_length + $style_length + 4 != $size} {
        error "the size of a text is $size, not [expr {$text_length + $style_length + 4}]"
    }
    if {$style_length < 2} {
        error "the style table of a text is cut short"
    }
    set styles [uint16 "Style count"]
    # The system also takes the count with its two bytes the other way round.
    set swapped [expr {(($styles & 0xff) << 8) | ($styles >> 8)}]
    if {$style_length != 2 + 20 * $styles && $style_length != 2 + 20 * $swapped} {
        error "the style table of a text has $style_length bytes, not [expr {2 + 20 * $styles}]"
    }
    blob [expr {$style_length - 2}] "Styles"
    set text [macroman $data]
    entry "Text as characters" $text
    return $text
}

# A data block: one byte for the class, then bytes.
proc load_data {ref size long} {
    set class [uint8]
    entry "Class" [named DATA_CLASS $class] 1 [expr {[pos] - 1}]
    if {$long} {
        set size [uint32 "Long size"]
    } elseif {$class == 8} {
        # An Apple event descriptor: an application, an alias, a date.
        if {$size < 94} {
            error "the size of a descriptor is $size, less than its 94 bytes"
        }
        blob 82 "Start"
        set creator [code4 "Creator"]
        blob 4 "Bytes"
        set type [code4 "Type"]
        blob [expr {$size - 94}] "Content"
        return "descriptor $type, creator $creator"
    }
    set data [blob $size "Bytes"]
    set detail "$size bytes"
    switch -- $class {
        0 {
            if {$size > 0 && [regexp {^[\x20-\x7e]+$} $data]} {
                set detail "\"[brief $data]\""
            }
        }
        2 - 6 {
            binary scan $data cu* digits
            set number 0
            foreach digit $digits {
                set number [expr {($number << 8) | $digit}]
            }
            if {$class == 6} {
                if {$size >= 8 && $number >= (1 << 63)} {
                    set number [expr {$number - (1 << 64)}]
                }
                set detail $number
            } elseif {$number == 0} {
                set detail "nil"
            } elseif {$number == 0x79} {
                set detail "false"
            } elseif {$number == 0x7a} {
                set detail "true"
            } else {
                set detail [format 0x%x $number]
            }
        }
        11 {
            if {$size == 4} {
                binary scan $data Iu code
                set detail [code_text $code]
            } elseif {$size == 8} {
                binary scan $data IuIu class_code member_code
                set detail "[code_text $class_code] [code_text $member_code]"
            }
        }
        177 {
            set text [utf16be $data]
            remember_text $ref $text
            set detail "\"[brief $text]\""
        }
    }
    entry "Value" $detail
    return "class [named DATA_CLASS $class]: $detail"
}

# The last bytes of the file: the component, then the trailer.
proc trailer {} {
    set rest [expr {[len] - [pos]}]
    if {$rest < 12} {
        error "$rest bytes are left for a trailer of 12 bytes"
    }
    if {$rest == 13} {
        blob 1 "Padding"
    } elseif {$rest > 13} {
        blob [expr {$rest - 12}] "Bytes that are not an object"
    }
    sec_open "Trailer"
    chars 4 "Component"
    uint16 "Trailer version"
    set size [uint16 "Trailer size"]
    set offset [pos]
    set magic [uint32]
    entry "Trailer magic" [format %08x $magic] 4 $offset
    if {$size != $rest} {
        entry "Note" "the trailer says $size bytes, and $rest bytes follow the last object"
    }
    if {$magic != 0xfadedead} {
        entry "Note" "the magic of the trailer is not fa de de ad"
    }
    sec_close
}

# Reads a version of four characters. Returns it as the signed number that the system compares.
proc version {label} {
    binary scan [chars 4 $label] I number
    return $number
}

proc main {} {
    global pending
    # A file can start with a line for the shell.
    if {[len] >= 2 && [uint16] == 0x2321} {
        set count 2
        while {[uint8] != 0x0a} {
            incr count
        }
        goto 0
        chars [expr {$count + 1}] "Shell line"
    } else {
        goto 0
    }
    set start [pos]
    if {[len] - $start >= 28 && [bytes 8] eq "JsOsaDAS"} {
        # JavaScript for Automation: no bytecode, the source in a property list.
        goto $start
        chars 8 "Magic"
        chars 8 "Version"
        goto [expr {[len] - 6}]
        set size [uint16]
        goto [expr {$start + 16}]
        set rest [expr {[len] - [pos]}]
        if {$size < 12 || $size > $rest} {
            error "the trailer says $size bytes, and $rest bytes follow the version"
        }
        blob [expr {$rest - $size}] "Property list"
        trailer
        return
    }
    goto $start
    if {[chars 4 "Magic"] ne "Fasd"} {
        error "the magic is not Fasd"
    }
    if {[chars 4 "Magic"] ne "UAS "} {
        error "the second magic is not UAS"
    }
    # "1.10" is 0x312e3130, and "0.97" is 0x302e3937.
    set first [version "Version"]
    set second $first
    if {$first >= 0x312e3130} {
        set second [version "Second version"]
    }
    if {$first <= 0x302e3937} {
        entry "Note" "the system refuses this file: the version is not more than 0.97"
    }
    if {$second > 0x312e3130} {
        entry "Note" "the system refuses this file: the version is more than 1.10"
    }
    load_object 0 "Root"
    if {$pending ne ""} {
        entry "Note" "the loader read one more header, which no object uses" 5 [lindex $pending 3]
    }
    trailer
}

if {[catch {main} message]} {
    while {$depth > 0} {
        sec_close
    }
    entry "Error" "$message, near offset [pos]"
}
