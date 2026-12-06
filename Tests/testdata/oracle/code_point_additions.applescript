use scripting additions

on codePointProbe()
    set outside to string id {104, 105}
    set fromList to do shell script string id {108, 115}
    set fromChain to do shell script "echo " & string id {104, 105}
    set fromNumber to do shell script "echo " & character id 65
    set inBlock to offset of (string id {65}) in "xA"
    set inBlockChain to ASCII number ("" & string id {65})
    set inBlockNumber to ASCII number (character id 65)
    return {outside, fromList, fromChain, fromNumber, inBlock, inBlockChain, inBlockNumber}
end codePointProbe
