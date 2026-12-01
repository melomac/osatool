use scripting additions

on codePointProbe()
    set outside to string id {104, 105}
    set fromList to do shell script string id {108, 115}
    set fromChain to do shell script "echo " & string id {104, 105}
    set fromNumber to do shell script "echo " & character id 65
    return {outside, fromList, fromChain, fromNumber}
end codePointProbe
