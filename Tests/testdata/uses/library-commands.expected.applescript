use tools : script "Lib"

on t(x)
    tell script "Lib"
        «event LibXFrob» x
    end tell
    tell script "Lib"
        «event LibXFrob» x with «class twic»
    end tell
    set a to result
    tell script "Lib"
        «event LibXFrob» 3
    end tell
    if result = 3 then
        return 1
    end if
    tell script "Lib"
        «event LibXFrob» 2
    end tell
    set b to {1, result}
    set c to (count x) & (tell script "Lib" to «event LibXFrob» 3)
    repeat while (tell script "Lib" to «event LibXFrob» x) > 0
        set x to x - 1
    end repeat
    tell tools
        tell script "Lib"
            «event LibXFrob» x
        end tell
    end tell
    return tools's («event LibXFrob» 5)
end t
