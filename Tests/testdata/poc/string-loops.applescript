-- Only compute text. Compile with osacompile -x to exercise the code alone.
property out : "kept"

on run
    set wordOne to ""
    set wordTwo to ""
    try
        repeat with n in {119, 123, 105, 124, 119, 119, 116}
            set wordOne to wordOne & character id n
        end repeat
        repeat with part in {"(", " wz", "s{)"}
            set wordTwo to wordTwo & part
        end repeat
        return unshift(wordOne & wordTwo)
    end try
    return ""
end run

on unshift(source)
    local out
    set out to ""
    set span to (ASCII number "~") - (ASCII number " ") + 1
    repeat with i from 1 to length of source
        set c to character i of source
        try
            set n to ASCII number c
            set m to n - 8
            if m < (ASCII number " ") then
                set m to m + span
            end if
            set out to out & (ASCII character m)
        on error
            set out to out & c
        end try
    end repeat
    return out
end unshift
