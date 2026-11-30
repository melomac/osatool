on blocks(a)
    using terms from scripting additions -- on the first line
        log 1
    end using terms from -- on the last line
    log 2
    using terms from scripting additions
        log 3
        -- a comment ends the block
    end using terms from
    log 4
    using terms from scripting additions
        log 5

    end using terms from
    using terms from scripting additions
    end using terms from
    log 6
    using terms from scripting additions
        using terms from scripting additions
            log 7
        end using terms from
        log 8
    end using terms from
    if a then
        using terms from scripting additions
            log 9
        end using terms from
        log 10
    end if
    using terms from scripting additions
        if a then
            log 11
        end if
    end using terms from
    -- before the last block
    using terms from scripting additions
        log 12
    end using terms from
end blocks
