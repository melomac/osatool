use tools : script "Lib"

on t(x)
    frobnicate x
    set a to frobnicate x with twice over
    if (frobnicate 3) = 3 then
        return 1
    end if
    set b to {1, (frobnicate 2)}
    set c to (count x) & (frobnicate 3)
    repeat while (frobnicate x) > 0
        set x to x - 1
    end repeat
    tell tools
        frobnicate x
    end tell
    return tools's (frobnicate 5)
end t
