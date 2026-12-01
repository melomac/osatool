on codePointProbe(n)
    set fromList to "curl"
    set fromNumber to "a-b"
    set fromVariable to "x" & character id n of it & "yz"
    set unicodeForm to "hi"
    set kept to a reference to character id 65
    tell current application
        set inBlock to "x" & string id {66} & "y"
        set mine to "xBCD"
    end tell
    return do shell script "echo hi"
end codePointProbe
