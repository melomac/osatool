-- a script with comments
-- on two lines
property p : 1 -- one
# before q
property q : 2

(* before f *)
on f(x) -- on the line of f
    return x + p
end f -- after f

-- before the object
script helper -- on the script line
    -- first in the object
    property n : 0 # none yet

    -- before bump
    on bump()
        set n to n + 1
    end bump -- after bump

    -- last in the object
end script -- after the object

-- before the first statement
set v to f(1) -- on a statement
-- between two statements
if v = 2 then -- on a top level if
    -- inside it
    log q
end if
log v
-- the last line
