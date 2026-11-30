-- before the object
script worker -- on the script line
    property total : 0

    -- before a statement of the object
    set total to total + 1
    -- between two statements of the object
    if total > 1 then -- on a block of the object
        -- inside the block
        log total
    end if
    log total -- on a statement of the object
end script

-- before the statement of the script
run worker
