on positions(a)
    -- first line of the handler
    set x to 1 -- at the end of a line
    (* a block comment *)
    if a then -- on the if line
        log 1
        -- last line of then
    else if x = 2 then # on the else if line
        log 2
    else (* on the else line *)
        -- first line of else
        log 3
    end if -- on the end if line
    repeat 2 times -- on the repeat line
        -- alone in a block
    end repeat
    try -- on the try line
        log 4
    on error -- on the error line
        log 5
        -- last line of on error
    end try -- on the end try line
    tell me -- on the tell line
        log 6
        -- two comments
        -- end this block
    end tell
    considering case -- on the considering line
        log 7
    end considering # on the end considering line
    with timeout of 5 seconds -- on the timeout line
        log 8
    end timeout
    repeat with i from 1 to 2
        -- first line of a loop
        log i -- on the last statement of a loop
    end repeat -- on the end repeat line
    if a then
        log 9
    end if (* after the last block *)
    return x -- on the last statement
    -- last line of the handler
end positions

on empty(a)
    repeat 2 times -- a loop of nothing
    end repeat
    if a then -- nothing here
    else -- and nothing there
    end if
    try -- nothing to try
    on error -- nothing to catch
    end try
end empty

on only_a_comment()
    -- nothing else
end only_a_comment

on nothing() -- on the line of a handler of nothing
end nothing
