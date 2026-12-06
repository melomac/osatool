to forms(a, x)
    if a then log 1
    if a then
        log 2
    end if
    tell x to log 3
    tell x
        log 4
    end tell
    if a then tell x to log 5
    tell x to if a then log 6
    if a then if x then log 7
    if a then repeat 2 times
        log 8
    end repeat
    tell x to if a then
        log 9
    end if
    get x
    get item 1 of x
    x
    if a then get x
    if a then log 10 -- after a one line if
    tell x to log 11 # after a one line tell
    if a then
        log 12
    else
        log 13
    end if
    repeat 2 times
        if a then exit repeat
    end repeat
    repeat 2 times
        get x
    end repeat
    if a then return x
    get count x
end forms

on helper(a)
    return a
end helper

to run
    forms(true, me)
end run
