# What the Makefile needs from Homebrew beyond Xcode: `make brew` installs it.

# `make format` and `make lint`
brew "swiftformat"

# `make fuzz`: libFuzzer is not part of Xcode's Swift. swiftly installs the Swift of swift.org that .swift-version names.
brew "swiftly"

# `make test`: the tests of the Kaitai Struct description need its compiler, and uv to run the parser that the compiler makes.
# Without these two, the other tests still run.
brew "kaitai-struct-compiler"
brew "uv"
