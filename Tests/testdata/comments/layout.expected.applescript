-- a script with its own spacing
-- between its declarations


use framework "Foundation" -- for its text
-- the words of the system
use scripting additions # as usual
use AppleScript version "2.4" (* or later *)
property p : 1


property q : 2
on f()
    return p
end f
on g()
    return q
end g



script s

    property n : 0
    on h()
        return n
    end h

end script
-- right after the object
set v to f()

log v
-- the end
