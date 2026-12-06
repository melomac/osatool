use AppleScript version "2.4"
use scripting additions
use framework "Foundation"
property whole : 42
property half : 0.5
property tenThousand : 1.0E+4
property tooLarge : 5.36870912E+8
property exact : 3.141592653589793
property zero : -0.0
property greeting : "She said \"hello\",\tthen left.\n"
property nothing : missing value
property bytes : «data rdat6F7361746F6F6C»
property settings : {name:"osatool", version:"1.0", |my label|:1, |count|:2, verbose:false}
property defaults : settings
property kinds : {integer, real, text, list, record, date, missing value}
property chain : [1, "two", {3}]
property frontWindow : a reference to window 1 of application "Finder"
property calls : 0

on wordsOfEachKind(someone)
    set answer to display dialog "Hello, " & someone buttons {"No", "Yes"} default button 2 with icon note giving up after 30
    if button returned of answer = "Yes" and not gave up of answer then
        return length of someone as text
    end if
    return my greet(someone)
end wordsOfEachKind

on greet(someone)
    tell me
        log "Hello, " & someone
    end tell
    if someone = "" then
        return missing value
    end if
    set r to someone
    r
    if r = "you" then
        repeat 2 times
            log r
        end repeat
    end if
    return someone
end greet

on wordsOfTheAuthor(x, a, b)
    set r to item 1 of x
    set r to item -1 of x
    set r to item 2 of x
    set r to every item of x
    set r to length of x
    set r to greeting of me
    set r to rest of x
    set r to a = b
    set r to a ≠ b
    set r to a < b
    set r to a > b
    set r to a ≥ b
    set r to a starts with b
    set r to x contains a
    set r to not (x contains a)
    return r
end wordsOfTheAuthor

on operators(a, b, c, x)
    set r to a + b * (c ^ 2)
    set r to (a + b) * c
    set r to a ^ (b ^ c)
    set r to a * (greet(b))
    set r to -(item 3 of x)
    set r to -(-a)
    set r to (length of x) + 1
    set r to not (a = b)
    set r to (a = b) = c
    set r to a = b as text
    set r to x contains (a as text)
    set r to a ≥ b and b ≠ c or not (x starts with {a})
    set r to a div b + a mod b
    set r to a & b & c as text
    set r to (a reference to item 1 of x) & b
    return r
end operators

on specifiers(x, i, order)
    set r to item 1 of x
    set r to item -1 of x
    set r to items 2 thru 4 of x
    set r to items (i + 1) thru (count x) of x
    set r to item (item i of order) of x
    set r to middle item of x
    set r to some item of x
    set r to every integer of x
    set r to (every item of x whose class = integer) as text
    set r to text 2 thru -2 of "showcase"
    set r to text from word 2 to word 4 of "one two three four five"
    set r to character id 65
    set r to rest of reverse of x
    set r to {length, class} of x
    set r to {name of settings, |my label| of settings}
    set r to count each item of x
    set r to number of every item of x
    set r to a reference to item i of x
    set contents of r to 0
    set r to greet(get item i of x)
    set {r, i} to {i, r}
    copy x to twin
    copy x to {name of settings, twin}
    return {r, i, twin}
end specifiers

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
        if contents of n = "" then
            return total
        end if
    end repeat
    repeat while total > 10
        set total to total div 2
    end repeat
    repeat until total < 0
        set total to total - 1
    end repeat
    repeat 3 times
        set total to total + 1
    end repeat
    repeat
        if total > 5 then
            exit repeat
        end if
        set total to total + 1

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
        tell application "Finder"
            set same to exists desktop
        end tell
    end timeout
    return total
end blocks

on shout of message above low under high given size:level, echo:repeated
    if repeated then
        return message & message
    end if
    return {message, low, high, level}
end shout

on area({width:w, height:h}, {x, y})
    return {w * h, x + y}
end area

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
    set r to shout of (r & "!") without echo above (1 + 1) under 9 given size:3
    return area({width:2, height:3}, {0, 0})
end labels

on names(x)
    set |my name| to "osatool"
    set |count| to 2
    set {|st|, |relative|, |volume|} to {1, 2, 3}
    set start to "Ready?"
    display dialog |start| with icon note
    set buttons to {"Go"}
    display dialog start buttons |buttons|
    set nearest to x
    set closest to |nearest|
    copy x to duplicate
    set (duplicate) to x
    return {|my name|, |count|, start, buttons, nearest, closest}
end names

on wordsAsVariables(name, key)
    local size
    global index
    set size to name
    if size = index then
        return «property kMsg»
    end if
    return {name, its name, size, index, key}
end wordsAsVariables

on joined(parts, separator)
    set saved to text item delimiters
    set text item delimiters to separator
    set r to parts as text
    set text item delimiters to saved
    return r
end joined

on pieces()
    set a to "ec"
    set b to a & "ho " & (ASCII character 45) & "n " & quote & "osa" & "tool" & quote
    set c to character id 111 & "k"
    set d to string id {104, 105}
    return {(do shell script b), c, d}
end pieces

on hiddenCharacters()
    return {"Bonjour !", "cu‍rl"}
end hiddenCharacters

on finder(title)
    tell application "Finder"
        set bigFiles to name of (every file of desktop whose size > 1024)
        set n to count (every folder of home whose name starts with "D")
        if (exists folder "Documents" of home) then
            set w to make new Finder window to folder "Documents" of home
            set bounds of w to {0, 0, 800, 600}
            set current view of w to list view
        end if
        set others to {window id 7, window after window 1, folder title of home, folder named title of home}
        return {bigFiles, n, others, items 1 thru 2 of desktop, name of startup disk}
    end tell
end finder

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

on textEdit()
    if application "TextEdit" is not running then
        return missing value
    end if
    tell application "TextEdit"
        set a to color of word 1 of text of document 1
        tell word 1 of text of document 1
            set b to its color
        end tell
        set c to {every color of document 1, colors 1 thru 2 of document 1}
        return {a, b, c, documents 1 thru 2}
    end tell
end textEdit

on wordsOf(target)
    using terms from application "Finder"
        tell target
            set n to name of every Finder window
        end tell
        tell application id "com.apple.finder"
            set m to name of startup disk
        end tell
        ignoring application responses
            tell application "Finder"
                activate
            end tell
        end ignoring
        return {n, m}
    end using terms from
end wordsOf

on rawCodes(v)
    «event abcdefgh» 2 given «class kfil»:v, name:v
    «event abcdefgh» with «class flag» without «class nope»
    «event coresetd» v given «class data»:2
    set r to v as «class pnam»
    set r to «class ctxt» id 5 of v
    set r to «constant ****yes »
    set r to «class pALL» of v
    return {r, «class abcd», «constant ****wxyz», «constant abcdno  », «property ret »}
end rawCodes

on additions(f)
    set picked to choose from list {"a", "b"} with prompt "Which one?" default items {"a"} with multiple selections allowed without empty selection allowed
    set desk to path to desktop folder from user domain as text
    set n to offset of "an" in "banana"
    set n to offset of "o" in (name of settings)
    set letter to ASCII character (n + 64)
    set r to round 2.5 rounding up
    set six to random number from 1 to 6
    display notification "Done" with title "osatool" subtitle "showcase"
    set t to do shell script ("date" as text)
    write t to (f as alias)
    return {picked, desk, n, letter, r, six, (current date) + 2 * days}
end additions

on tableView:table objectValueForTableColumn:column row:r
    set phrase to current application's NSString's stringWithString:"a b"
    set parts to phrase's componentsSeparatedByString:" "
    set both to current application's NSString's stringWithFormat_("%@ %@", phrase, r)
    repeat with part in parts
        (table's addObject:part |error|:(missing value))
    end repeat
    return (parts's objectAtIndex:(r - 1)) as text
end tableView:objectValueForTableColumn:row:

on counted()
    local spare
    global lastCall
    set lastCall to current date
    set calls to calls + 1
    return calls
end counted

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

property describeSquare : describe of Square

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

script Counter
    global total

    script Step
        on add(n)
            set total to total + n
            return total
        end add
    end script
end script

return Square's describe()
