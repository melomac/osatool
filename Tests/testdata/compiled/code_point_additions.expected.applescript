use scripting additions

on codePointProbe()
    set outside to "hi"
    set fromList to do shell script "ls"
    set fromChain to do shell script "echo hi"
    set fromNumber to do shell script "echo A"
    set inBlock to offset of string id {65} in "xA"
    set inBlockChain to ASCII number ("" & string id {65})
    set inBlockNumber to ASCII number "A"
    return {outside, fromList, fromChain, fromNumber, inBlock, inBlockChain, inBlockNumber}
end codePointProbe
