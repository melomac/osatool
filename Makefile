.PHONY: all
all: release

# ----------------------------------------------------------------------------
# Swift
# ----------------------------------------------------------------------------

SWIFT_FILES = Sources Tests Fuzz Package.swift

.PHONY: debug
debug:
	swift build

# OSATOOL_SAMPLES and OSATOOL_APPLE_TOOLS are read from the environment (see INTERNALS.md).
.PHONY: test
test:
	swift test

# The whole table of forged scripts: a normal test run takes a part of it (see INTERNALS.md).
.PHONY: forgery
forgery:
	OSATOOL_FORGERY=1 swift test --filter forged

.PHONY: format
format:
	swiftformat $(SWIFT_FILES) --verbose

.PHONY: lint
lint:
	swiftformat $(SWIFT_FILES) --lint

.PHONY: clean
clean:
	swift package clean

# ----------------------------------------------------------------------------
# Xcode
# ----------------------------------------------------------------------------

PRODUCT_NAME = osatool
PACKAGE_NAME = $(PRODUCT_NAME)-Package
CONFIG_PATH ?= $(PRODUCT_NAME).xcconfig
XCODE_FLAGS = -xcconfig $(CONFIG_PATH) -destination platform=macOS

INSTALL_PATH ?= /usr/local/bin/
ARCHIVE_PATH  = /tmp/$(PRODUCT_NAME).zip

.PHONY: release
release: xcode
	xcodebuild build -scheme $(PRODUCT_NAME) $(XCODE_FLAGS) -configuration Release

.PHONY: xcode-debug
xcode-debug: xcode
	xcodebuild build -scheme $(PRODUCT_NAME) $(XCODE_FLAGS) -configuration Debug

.PHONY: xcode-test
xcode-test: xcode
	xcodebuild test -scheme $(PACKAGE_NAME) $(XCODE_FLAGS)

.PHONY: xcode-clean
xcode-clean: xcode
	xcodebuild clean -scheme $(PRODUCT_NAME) $(XCODE_FLAGS) -alltargets
	rm -rf /tmp/$(PRODUCT_NAME).dst

.PHONY: install
install: release
	cp /tmp/$(PRODUCT_NAME).dst/usr/local/bin/$(PRODUCT_NAME) $(INSTALL_PATH)

.PHONY: zip
zip: release
	rm -f $(ARCHIVE_PATH)
	zip -j $(ARCHIVE_PATH) /tmp/$(PRODUCT_NAME).dst/usr/local/bin/$(PRODUCT_NAME) LICENSE NOTICE

# ----------------------------------------------------------------------------
# Setup dependencies
# ----------------------------------------------------------------------------

.PHONY: xcode
xcode:
	xcode-select --print-path
	xcodebuild -runFirstLaunch

.PHONY: brew
brew: xcode
	[ -f /etc/paths.d/*brew ] \
	|| /bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
	&& eval "$$(/usr/libexec/path_helper)" \
	&& ( HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_OFFLINE=1 brew bundle check --no-upgrade --file Brewfile || brew bundle --file Brewfile )

# ----------------------------------------------------------------------------
# Fuzzing (see INTERNALS.md and Scripts/fuzz.sh)
# ----------------------------------------------------------------------------

FUZZ_SECONDS ?= 900
FUZZ_FLAGS ?=

# The tree of the fuzzers: their build, their corpora and what they found.
OSATOOL_FUZZ_DIR ?= .build/fuzz

# The five targets at the same time. They share the CPUs of the machine.
.PHONY: fuzz
fuzz:
	Scripts/fuzz.sh -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# Compiled scripts: disassemble and decompile.
.PHONY: fuzz-scripts
fuzz-scripts:
	Scripts/fuzz.sh scripts -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# The code of one function: the checks of its shape and of its stack, and the rebuilding of its statements.
.PHONY: fuzz-bytecode
fuzz-bytecode:
	Scripts/fuzz.sh bytecode -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# The files `osatool terminology learn` reads.
.PHONY: fuzz-terminology
fuzz-terminology:
	Scripts/fuzz.sh terminology -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# The files that hold a script: a resource fork, an AppleDouble file, a script inside other data.
.PHONY: fuzz-containers
fuzz-containers:
	Scripts/fuzz.sh containers -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# The texts that a program draws: the lexers of an AppleScript and of a JavaScript, and the lines of the template tree.
.PHONY: fuzz-sources
fuzz-sources:
	Scripts/fuzz.sh sources -max_total_time=$(FUZZ_SECONDS) $(FUZZ_FLAGS)

# Makes the corpora small again: in each one, only the files that reach
# something more than the others stay. With FUZZ_FROM, takes such files
# from the corpora of another tree.
.PHONY: fuzz-merge
fuzz-merge:
	Scripts/fuzz.sh merge $(FUZZ_FROM)

# A report of the code that the corpora reach.
.PHONY: fuzz-coverage
fuzz-coverage:
	Scripts/fuzz.sh coverage

# The builds of the fuzzers, and the coverage report. The corpora and
# what the fuzzers found stay.
.PHONY: fuzz-clean
fuzz-clean:
	rm -rf $(OSATOOL_FUZZ_DIR)/swiftpm $(OSATOOL_FUZZ_DIR)/coverage

# ----------------------------------------------------------------------------
# Housekeeping
# ----------------------------------------------------------------------------

# Kept: the local Xcode settings. The tree of the fuzzers goes with
# .build: set OSATOOL_FUZZ_DIR to a folder outside the project to keep it.
.PHONY: distclean
distclean: clean xcode-clean
	git clean -dx --force --exclude local.xcconfig
