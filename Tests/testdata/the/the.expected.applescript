-- The word `the` before a value: the file keeps it, and it is no comment.
on f(x)
    set the y to the x
    set y to the length of the x -- at the end of a line
    set y to the x & the "a" & the {1, 2}
    (* before a line *)
    set y to the first item of the x
    (**)
    if the y is 1 then return the x
    repeat with i in the x
        log the i
    end repeat
    tell the x to count
    set y to the x & the y
    return the result
end f
