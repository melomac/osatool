import Terminology

/**
 The tokens of a source text that is no compiled script: the text of
 a file that its author wrote, like `.applescript` and `.js`. A
 program draws such a text in the colours of a decompiled source. The
 source of a compiled script has its tokens with it, and they are
 exact (`DecompileResult.readTokens`).

 ```
 appleScript    `AppleScriptLexer`: a word is looked up in the dictionaries
 javaScript     `JavaScriptLexer`: the lexer of the source of a JXA script
 ```

 Neither lexer reads the grammar, and neither fails: the text can be
 any text. The tokens come in the order of the text, each one starts
 where the one before ends, and together they are all of the text.
 Their places are in bytes of UTF-8.

 A hidden character is not a token of its own, as it is in the source
 of a compiled script: `HiddenCharacter.read` finds the ones that the
 text of a token has.

 It is public on the branch `app` only: this branch is not pushed to
 the public repository.

 - `terminology`: the dictionaries whose words are known in an
   AppleScript. `nil`: the ones inside the program. A program that was
   linked without them knows no word: every word is then a variable.
   A JavaScript text has no such words.
 */
public func sourceTokens(_ source: String, language: ScriptLanguage, terminology: ScriptingTerminology? = nil) -> [SourceToken] {
    switch language {
    case .appleScript:
        var lexer = AppleScriptLexer(source, registry: terminology?.registry ?? (try? Registry.default()))
        return lexer.read()
    case .javaScript:
        var lexer = JavaScriptLexer(Array(source.utf8))
        var tokens: [SourceToken] = []
        var start = 0
        while let token = lexer.next() {
            tokens.append(SourceToken(kind: token.kind, range: start ..< start + token.length))
            start += token.length
        }
        return tokens
    }
}
