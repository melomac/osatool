-- An object given by its place: the file keeps how the source wrote it.
on f(x, y)
    set a to {first item of x, second item of x, third item of x, fourth item of x, fifth item of x}
    set b to {sixth item of x, seventh item of x, eighth item of x, ninth item of x, tenth item of x}
    set c to {last item of x, front item of x, back item of x}
    set d to {1st item of x, 2nd item of x, 3rd item of x, 4th item of x, 11th item of x, 12th item of x, 13th item of x}
    set e to {21st item of x, 22nd item of x, 103rd item of x, 0th item of x, -1th item of x}
    set g to {item 1 of x, item -1 of x, item 11 of x} -- the number after the class
    set last word of last paragraph of x to first character of y
    tell y
        set h to {front window, name of last window, 2nd window}
    end tell
    return {first item, last item of me, first text item of a, last word of b}
end f
