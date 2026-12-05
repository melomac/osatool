-- The words of an expression: the file keeps how the source wrote them.
on f(x, y)
    set the a to the name of the x
    set b to {x's name, x's item 1's name, name in x, my q, its name}
    set c to {items of x, every item of x, x's words, the last word of the last paragraph of x}
    if x is y then return the x
    if x is not y and x is equal to y or x is not equal to y then log 1
    set d to {x is less than y, x comes before y, x is not greater than or equal to y}
    set e to {x is greater than y, x comes after y, x is not less than or equal to y}
    set g to {x is less than or equal to y, x does not come after y, x is not greater than y}
    set h to {x is greater than or equal to y, x does not come before y, x is not less than y}
    set i to {x begins with y, x starts with y, x ends with y, x contains y, x is in y}
    set j to {x does not contain y, x is not in y, x does not start with y, x does not end with y}
    set k to {x = y, x ≠ y, x < y, x > y, x ≤ y, x ≥ y} -- the signs
    tell y
        set l to {its name, my name, name, x's name, its first item, my q's name}
    end tell
    copy the x to the end of the b
    set the name of the x to the y's name
    return the result
end f
