-- Only compute text. Compile with osacompile -x to exercise the code alone.
on run
    set delta to 3 + 4
    set valuesList to {118, 122, 104}
    set wordOne to fromNumbers(valuesList, delta)
    set wordTwo to my fromText("ØÓÓÐ")
    set parts to {"wo", "r", "ks"}
    set wordThree to my joinParts(parts)
    set lastPoint to 30 + 3
    return wordOne & wordTwo & " " & wordThree & character id lastPoint
end run

on fromNumbers(valuesList, delta)
    set answer to ""
    repeat with v in valuesList
        set answer to answer & (character id (v - delta))
    end repeat
    return answer
end fromNumbers

on fromText(sourceText)
    set points to id of sourceText
    repeat with v in points
        set contents of v to v - (102 - 2)
    end repeat
    return string id points
end fromText

on joinParts(parts)
    set answer to ""
    repeat with part in parts
        set answer to answer & part
    end repeat
    return answer
end joinParts
