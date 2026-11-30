-- about the script

property p : 1
property q : 2

property r : 3

on f(a)

    set x to 1

    if a then

        log 1


        log 2

    else
        log 3
        -- a comment, then an empty line end the block

    end if
    repeat 2 times
        log 4

    end repeat
    try
        log 5

    on error

        log 6
    end try
    tell me
        log 7

        -- an empty line, then a comment end the block
    end tell

    return x

end f

script s
    property n : 0

    property m : 1

    on h()

        return n
    end h
end script

set v to 1

-- between two statements

set w to 2


log v
log w
