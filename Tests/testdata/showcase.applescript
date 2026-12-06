(*
    A script made to show what osatool prints.

        osatool decompile showcase.scpt                   this source, with its comments
        osatool decompile --code-only showcase.scpt       the source that the code alone gives
        osatool decompile --pass strings showcase.scpt    the text of `pieces` in one piece
        osatool disassemble showcase.scpt                 the bytecode listing

    Each handler shows one part of the language, with the forms that need care.
    The script is made to be read. When it runs, it only describes a square.
*)
use AppleScript version "2.4"
use scripting additions
use framework "Foundation"

-- Values. A real number has every digit that is needed to read the same number again. The source has no date: the compiler reads the text of a date with the settings of the Mac.
property whole : 42
property half : 0.5
property tenThousand : 1.0E+4
property tooLarge : 5.36870912E+8 -- 536870912 in a source: the compiler stores a real number
property exact : 3.141592653589793 -- Apple's tools print 3.14159265359, which is another number
property zero : -0.0 -- zero keeps its sign, and Apple's tools print 0.0
property greeting : "She said \"hello\",\tthen left.\n" -- Apple's tools print the tab and the line end themselves
property nothing : missing value
property bytes : «data rdat6F7361746F6F6C»
property settings : {name:"osatool", version:"1.0", |my label|:1, |count|:2, verbose:false}
property defaults : settings -- the file stores one record for the two properties, so the second one has the name of the first
property kinds : {integer, real, text, list, record, date, missing value}
property chain : [1, "two", {3}] -- a linked list, between brackets
property frontWindow : a reference to window 1 of application "Finder" -- without `a reference to`, the compiler asks the Finder for the window
property calls : 0

-- Words. Each word has the colour of what it is, as in Script Editor.
on wordsOfEachKind(someone)
    set answer to display dialog "Hello, " & someone buttons {"No", "Yes"} default button 2 with icon note giving up after 30
    if button returned of answer = "Yes" and not gave up of answer then
        return length of someone as text
    end if
    return my greet(someone)
end wordsOfEachKind

-- Forms that only an editable script keeps. From the code alone, they are `on`, a `tell` block, an `if` block and `r`.
to greet(someone)
    tell me to log "Hello, " & someone
    if someone = "" then return missing value
    set r to someone
    get r
    if r = "you" then repeat 2 times -- any one statement can follow `then`, also a block
        log r
    end repeat
    return someone
end greet

-- Words that only an editable script keeps. From the code alone, they are `item 1 of x`, `length of x`, `a = b` and `not (x contains a)`.
on wordsOfTheAuthor(x, a, b)
    set r to first item of x
    set r to last item of x
    set r to 2nd item of x
    set r to items of x
    set r to x's length
    set r to my greeting
    set r to the rest of x
    set r to a is b
    set r to a is not b
    set r to a is less than b
    set r to a comes after b
    set r to a is greater than or equal to b
    set r to a begins with b
    set r to a is in x
    set r to x does not contain a
    return r
end wordsOfTheAuthor

-- Operators. The parentheses are those that the compiler needs, and those that Apple's tools write.
on operators(a, b, c, x)
    set r to a + b * (c ^ 2)
    set r to (a + b) * c # a comment keeps its mark: `--` or `#`
    set r to a ^ (b ^ c) (* or these two *)
    set r to a * (greet(b)) -- a call on the right of `*`: Apple's tools write these parentheses, and the tool does the same
    set r to -(item 3 of x) -- a minus sign compiles only before a name or a number
    set r to -(-a) -- two minus signs start a comment
    set r to (length of x) + 1 -- a reference beside an operator of numbers
    set r to not (a = b)
    set r to (a = b) = c -- two comparisons do not compile one after the other
    set r to a = b as text
    set r to x contains (a as text)
    set r to a ≥ b and b ≠ c or not (x starts with {a})
    set r to a div b + a mod b
    set r to a & b & c as text
    set r to (a reference to item 1 of x) & b -- `a reference to` takes all that follows it
    return r
end operators

-- Object specifiers.
on specifiers(x, i, order)
    set r to item 1 of x
    set r to item -1 of x
    set r to items 2 thru 4 of x -- a range has the plural name of the class
    set r to items (i + 1) thru (count x) of x
    set r to item (item i of order) of x -- without parentheses, `of` splits the index
    set r to middle item of x
    set r to some item of x
    set r to every integer of x
    set r to (every item of x whose class = integer) as text -- a filter takes all that follows it
    set r to text 2 thru -2 of "showcase"
    set r to text from word 2 to word 4 of "one two three four five"
    set r to character id 65
    set r to rest of reverse of x
    set r to {length, class} of x -- several parts of one object
    set r to {name of settings, |my label| of settings}
    set r to count each item of x -- `each` and `every` are two codes here
    set r to number of every item of x
    set r to a reference to item i of x
    set contents of r to 0
    set r to greet(get item i of x) -- the tool prints `get` only where it changes the code, as in an argument
    set {r, i} to {i, r}
    copy x to twin
    copy x to {name of settings, twin} -- a part of a pattern can be a reference
    return {r, i, twin}
end specifiers

-- Blocks.
on blocks(limit, names)
    set total to 0
    repeat with i from 1 to limit by 2
        if i mod 3 = 0 then
            set total to total + i
        else if i > 100 then
            exit repeat
        else
            set total to total - 1
        end if
    end repeat
    repeat with n in names
        if contents of n = "" then return total
    end repeat
    repeat while total > 10
        set total to total div 2
    end repeat
    repeat until total < 0
        set total to total - 1
    end repeat
    repeat 3 times
        set total to total + 1 -- the last statement of a loop keeps a copy of its value: one more instruction, `Dup`
    end repeat

    repeat
        if total > 5 then exit repeat
        set total to total + 1
        -- a comment or an empty line that ends a block makes an instruction: the code alone gives an empty line here
    end repeat
    try
        error "Too large" number 1000 from total
    on error message number code from offender partial result parts to expected
        log {message, code, offender, parts, expected}
    end try
    try
        display dialog "Go on?"
    on error number -128
        return missing value
    end try
    considering case and diacriticals but ignoring white space
        set same to "a b" = "ab"
    end considering
    with timeout of 30 seconds
        tell application "Finder" to set same to exists desktop
    end timeout
    return total
end blocks

-- Handlers with labels. A call keeps the order of its labels, and nothing comes after `given`.
on shout of message above low under high given size:level, echo:repeated
    if repeated then return message & message
    return {message, low, high, level}
end shout

on area({width:w, height:h}, {x, y})
    return {w * h, x + y}
end area

-- Parameters with a class, with a value when the call gives none, and a parameter that is a value.
on typed(x as integer, y as {text, list})
    return {x, y}
end typed

on fullName given firstName:f : "?", lastName:l : missing value
    return {f, l}
end fullName

on exactly(1, {b, 2})
    return b
end exactly

on labels()
    set r to shout of "hello" above 1 under 9 with echo given size:3
    set r to shout of (r & "!") without echo above (1 + 1) under 9 given size:3 -- Apple's tools print the prepositions first: another order in the file
    return area({width:2, height:3}, {0, 0})
end labels

-- Names. A name is between bars where the compiler would read a word.
on names(x)
    set |my name| to "osatool"
    set |count| to 2
    set {|st|, |relative|, |volume|} to {1, 2, 3} -- a part of a word needs bars too: `1st`, `relative to`, `set volume`
    set start to "Ready?"
    display dialog |start| with icon note -- without bars, the compiler reads the operator `start with`
    set buttons to {"Go"}
    display dialog start buttons |buttons| -- in the arguments of a command, the word alone is its label
    set nearest to x
    set closest to |nearest| -- after `to`, the name would be a part of the word `to nearest`
    copy x to duplicate -- the word of a command can be the target of `copy`
    set (duplicate) to x -- and of `set`, where the compiler needs the parentheses
    return {|my name|, |count|, start, buttons, nearest, closest}
end names

-- A word of the language as the name of a variable. Alone, `name` is a property of the target: only a line of the handler makes it a variable.
on wordsAsVariables(name, key)
    local size
    global index
    set size to name
    if size = index then return «property kMsg» -- `return key` is one word of the language, a key of the keyboard
    return {name, its name, size, index, key} -- beside the variable, `its name` is the property again
end wordsAsVariables

-- Text.
on joined(parts, separator)
    set saved to text item delimiters
    set text item delimiters to separator
    set r to parts as text
    set text item delimiters to saved
    return r
end joined

-- Text in pieces. `--pass strings` joins the pieces that are proven to be text.
on pieces()
    set a to "ec"
    set b to a & "ho " & (ASCII character 45) & "n " & quote & "osa" & "tool" & quote
    set c to character id 111 & "k"
    set d to string id {104, 105}
    return {(do shell script b), c, d}
end pieces

-- Characters that a reader does not see: a narrow no-break space, and a joiner in the middle of a word. In colours, each one is marked.
on hiddenCharacters()
    return {"Bonjour !", "cu‍rl"}
end hiddenCharacters

-- The Finder. A filter that is the container of something needs parentheses.
on finder(title)
    tell application "Finder"
        set bigFiles to name of (every file of desktop whose size > 1024)
        set n to count (every folder of home whose name starts with "D")
        if (exists folder "Documents" of home) then
            set w to make new Finder window to folder "Documents" of home
            set bounds of w to {0, 0, 800, 600}
            set current view of w to list view
        end if
        set others to {window id 7, window after window 1, folder title of home, folder named title of home} -- `named` is in the code: the key is a name
        return {bigFiles, n, others, items 1 thru 2 of desktop, name of startup disk}
    end tell
end finder

-- System Events.
on systemEvents()
    tell application "System Events"
        tell (process 1 whose frontmost = true)
            keystroke "s" using {command down, shift down}
            set titles to name of every window
        end tell
        set isDark to dark mode of appearance preferences
    end tell
    return {titles, isDark}
end systemEvents

-- An application with script suites. `color` is a class and a property there.
on textEdit()
    if application "TextEdit" is not running then return missing value -- the file stores the test `running of application "TextEdit" ≠ true`
    tell application "TextEdit"
        set a to color of word 1 of text of document 1
        tell word 1 of text of document 1 to set b to its color
        set c to {every color of document 1, colors 1 thru 2 of document 1}
        return {a, b, c, documents 1 thru 2}
    end tell
end textEdit

-- Words that are known only in a block.
on wordsOf(target)
    using terms from application "Finder"
        tell target to set n to name of every Finder window
    end using terms from
    tell application id "com.apple.finder" to set m to name of startup disk
    ignoring application responses
        tell application "Finder" to activate
    end ignoring
    return {n, m}
end wordsOf

-- Codes that have no word, and codes whose word does not compile back to them. For these, Apple's tools print the word.
on rawCodes(v)
    «event abcdefgh» 2 given «class kfil»:v, name:v
    «event abcdefgh» with «class flag» without «class nope»
    «event coresetd» v given «class data»:2 -- `set` is a statement of the language: its event has only this form
    set r to v as «class pnam» -- the class with the code of the property `name`: `v as name` does not compile
    set r to «class ctxt» id 5 of v -- `text id 5 of v` does not compile
    set r to «constant ****yes » -- the word `yes` has the code of its own enumeration, 'savoyes '
    set r to «class pALL» of v -- `properties of v` would be every property of v
    return {r, «class abcd», «constant ****wxyz», «constant abcdno  », «property ret »} -- the last one is the global `return` with its code: the word gives other code here
end rawCodes

-- Commands of Standard Additions.
on additions(f)
    set picked to choose from list {"a", "b"} with prompt "Which one?" default items {"a"} with multiple selections allowed without empty selection allowed
    set desk to path to desktop folder from user domain as text
    set n to offset of "an" in "banana" -- under `use scripting additions`, the compiler puts this command in a `tell current application` block, which the tool does not print
    set n to offset of "o" in (name of settings) -- a value with a label of its command, here `of`, needs parentheses
    set letter to ASCII character (n + 64) -- after `ASCII character`, the compiler reads one term only
    set r to round 2.5 rounding up
    set six to random number from 1 to 6
    display notification "Done" with title "osatool" subtitle "showcase"
    set t to do shell script ("date" as text) -- a coercion that is given to a command needs parentheses
    write t to (f as alias)
    return {picked, desk, n, letter, r, six, (current date) + 2 * days}
end additions

-- A handler and calls with colons, for Objective-C. An argument that is not one term is in parentheses.
on tableView:table objectValueForTableColumn:column row:r
    set phrase to current application's NSString's stringWithString:"a b"
    set parts to phrase's componentsSeparatedByString:" "
    set both to current application's NSString's stringWithFormat_("%@ %@", phrase, r) -- three arguments for one `_`: this call has no form with colons
    repeat with part in parts
        (table's addObject:part |error|:(missing value)) -- in a `repeat with` loop, Apple's tools put the call in parentheses
    end repeat
    return (parts's objectAtIndex:(r - 1)) as text
end tableView:objectValueForTableColumn:row:

-- Variables. A `global` line and a `local` line make no instruction. The trace of a `local` line is the place of its names among the variables.
on counted()
    local spare
    global lastCall
    set lastCall to current date
    set calls to calls + 1
    return calls
end counted

-- Handlers that the system calls.
on open droppedItems
    repeat with anItem in droppedItems
        log POSIX path of anItem
    end repeat
end open

on idle
    return 60
end idle

on quit
    continue quit
end quit

-- Script objects.
script Shape
    property sides : 0

    on describe()
        return "a shape with " & sides of me & " sides"
    end describe
end script

script Square
    property parent : Shape
    property sides : 4

    on describe()
        return "a square: " & (continue describe())
    end describe
end script

property describeSquare : describe of Square -- the file keeps the handler alone: the tool finds the words `of Square`

-- A script object that a statement makes. Each call makes a new one, and the value of its property is worked out then.
on newTally(initial)
    script tally
        property sum : initial * 2

        on add(n)
            set sum to sum + n
            return sum
        end add
    end script
    return tally
end newTally

-- A `global` line outside the handlers. It makes no instruction: its only trace is a link from `Step` to `Counter`.
script Counter
    global total

    script Step
        on add(n)
            set total to total + n
            return total
        end add
    end script
end script

-- The statements of the script come last, wherever the author wrote them.
return Square's describe()
