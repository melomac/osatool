on make_counter(start)
    script counter -- kept: on the script line
        -- kept: first in the object
        property n : start -- kept: on a property

        (* kept: before a handler *)
        on bump() -- kept: on the handler line
            -- kept: first in the handler
            set n to n + 1
            return n -- kept: on a statement
        end bump -- kept: after the handler

        # kept: last in the object
    end script
    return counter
end make_counter
