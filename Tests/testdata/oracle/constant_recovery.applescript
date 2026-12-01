property tab : {2}

on constantProbe()
    set kept to "a" & space & "b" & "c"
    set fromProperty to tab & "a" & "b"
    set fromSet to quote & "a" & "b"
    set fromObject to linefeed & "a" & "b"
    set fromPattern to return & "a" & "b"
    return {kept, fromProperty, fromSet, fromObject, fromPattern}
end constantProbe

on changeConstants()
    set quote to {1}
    set linefeed of AppleScript to {3}
    set {return, x} to {{4}, 5}
end changeConstants
