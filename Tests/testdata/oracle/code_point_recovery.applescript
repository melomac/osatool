on codePointProbe(n)
    set fromList to string id {99, 117} & "rl"
    set fromNumber to "a" & character id 45 & "b"
    set fromVariable to "x" & character id n & "y" & "z"
    set unicodeForm to Unicode text id {104, 105}
    set kept to a reference to character id 65
    tell current application
        set inBlock to "x" & string id {66} & "y"
        set mine to "x" & character id 66 & my (string id {67, 68})
    end tell
    return do shell script "echo " & string id {104, 105}
end codePointProbe
