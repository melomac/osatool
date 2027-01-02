# Inside a compiled AppleScript

A compiled AppleScript file (`.scpt`) is a copy of the objects that the
AppleScript runtime keeps in memory: the script, its properties, its
handlers and their code.

This document explains three things:

* how such a file is built;
* how the system runs it;
* what a file that was changed by hand can hide from its reader.

It is written for people who read scripts that they did not write:
analysts, authors of tools, and curious readers. You do not need to know
`osatool` to read it. For each subject, the document also says what
`osatool` prints. The last section describes the tool itself: its
sources, its tests and its terminology files.

```
 source text ──▶ compiler  ──▶ .scpt file ──▶ loader  ──▶ objects ──▶ runtime
                 osacompile    "FasdUAS"      checks      in          runs the
                 Script Editor                the form    memory      code
```

The main idea is short. **The compiler is strict, and the system is
not.**

* The compiler writes code of one shape only.
* The loader and the runtime check very little of what they receive. So
  a file can be changed after it was compiled, and it still runs.
* A tool that reads such a file as if a compiler wrote it prints one
  script. The system runs another one.

Contents:

* [Words used here](#words-used-here)
* [Where the facts come from](#where-the-facts-come-from)
* [1. File format](#1-file-format)
* [2. Script structure](#2-script-structure)
* [3. Bytecode](#3-bytecode)
* [4. What the compiler always writes](#4-what-the-compiler-always-writes)
* [5. What a file changed by hand can do](#5-what-a-file-changed-by-hand-can-do)
* [6. Codes and words](#6-codes-and-words)
* [7. From the code back to the source](#7-from-the-code-back-to-the-source)
* [8. Reading a script that you do not trust](#8-reading-a-script-that-you-do-not-trust)
* [9. Checking a fact yourself](#9-checking-a-fact-yourself)
* [10. Inside the tool](#10-inside-the-tool)

## Words used here

| Word                   | Meaning                                                             |
|------------------------|---------------------------------------------------------------------|
| the compiler           | the program that compiles source text: `osacompile`, Script Editor  |
| the system             | AppleScript.framework: it loads the file and runs its code          |
| the loader             | the part of the system that reads the file into objects             |
| the runtime            | the part of the system that runs the code                           |
| the tool               | `osatool`                                                           |
| a file changed by hand | a compiled file whose bytes were edited after the compiler wrote it |
| a handler              | `on name(…) … end name` in the source                               |
| a function             | what a handler is in the file: names, literals and bytecode         |
| a literal              | a value stored in a function: the code uses it by its number        |
| an instruction         | one operation of the bytecode: one byte, then its operands          |
| a block, in the file   | an object that holds references or bytes (section 1.5)              |
| a block, in the code   | the statements of an `if`, a `repeat`, a `try`, a `tell`, …         |
| nested                 | a nested X is an X inside another X                                 |
| enclosing              | the enclosing X of a thing is the X that contains it                |
| a diagnostic           | a message of the tool about a problem, on standard error            |
| a finding              | a diagnostic about code that a compiler does not write              |

## Where the facts come from

Each fact in this document comes from one of three sources. Most facts
also have a test in this project.

1. **Read in the system:** A name in parentheses, such as (`BCJump`), is
   the function of AppleScript.framework where the behaviour was read.
2. **Tested with the compiler:** A small script is compiled with
   `osacompile`. Then the compiled file is compared with the compiled
   file of another small script.
   [Section 9](#9-checking-a-fact-yourself) explains how to do it.
3. **Seen in files:** These files are the compiled scripts of macOS and
   of its applications, and the test files of this project.

The files are current files: they have version `1.10` of the format. The
system was read on a recent macOS. An older system can behave
differently.

### How the framework was read

AppleScript.framework holds the compiler, the loader and the runtime. On
a current macOS, its code is not a file on the disk. The folder of the
framework holds only resources:

```
 /System/Library/PrivateFrameworks/AppleScript.framework/
   AppleScript ──▶ Versions/Current/AppleScript     a link to a file that is not there
   Versions/A/Resources
   Versions/A/_CodeSignature
```

The code of all the libraries of the system is in one set of files, the
dyld shared cache. On a Mac with Apple silicon:

```
 /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/
   dyld_shared_cache_arm64e
   dyld_shared_cache_arm64e.01
   dyld_shared_cache_arm64e.02
   …
```

[IDA Pro][] opens this cache and loads one library from it. We loaded
AppleScript.framework in this way, and we read its code there. The code
that reads a JXA script is in another library of the same cache,
JavaScriptOSA.framework.

The framework keeps the names of its functions, with the types of
their parameters: `FasLoadValueBlock(TFasLoadTable *, short, unsigned
short)`. A name says what a function is for, so a question about the
format leads to one function:

| Names          | What they are                              | Examples in this document                                                        |
|----------------|--------------------------------------------|----------------------------------------------------------------------------------|
| `FasLoad…`     | the loader: it reads the objects of a file | `FasLoadUserIdentifier`, `FasLoad_SanitizeLoadedObject`                          |
| `BC…`          | the runtime: it runs the instructions      | `BCJump`, `BCMakeList`, `BCOf`, `BCHandleError`, `BCUndefined`                   |
| `UAS…_Compile` | the compiler: one kind of statement each   | `UASConditional_Compile`, `UASRepeatWithTest_Compile`, `UASErrorHandler_Compile` |
| `UAS…`         | other functions of the system              | `UASExecute1`, which runs the code, and `UASInternUserIdentifier`                |
| `T…`           | the types of the system                    | `TGCStack`, `TInferiorRefList`, `TUASFrameType`                                  |

We did not read the framework alone. [ida-mcp][] is the MCP server of
IDA: it lets an AI agent work in an IDA database at the same time as the
person in front of IDA. In this project, the agent was Claude Mythos.
For each question, the agent asked IDA for the decompiled code of a
function, followed the calls to this function and from it, and read the
tables that the function uses.

### From a question to a test

The framework alone does not give a fact, and a test script alone does
not give one either. Each fact of this document comes from both, in a
loop:

```
 a question ──▶ small scripts ──▶ osacompile ──▶ compiled files, compared
     ▲                                                     │
     │                                                     ▼
 a better tool,   ◀──   a fact   ◀──   the function of the framework that
 a probe, a test                       loads, runs or writes that part
```

1. **A question:** The loop starts with something that the tool cannot
   explain: a byte that it cannot name, an instruction whose operand it
   does not know, or a script whose printed source does not compile back
   to the same data.
2. **Small scripts:** We write the smallest script that has this thing,
   and a second script that differs by one line. `osacompile` compiles
   both. The difference between the two files is what the compiler
   writes for that line ([section 9](#9-checking-a-fact-yourself)). The
   listing of `osatool disassemble` shows the code of each file. The
   template for Hex Fiend, `Templates/AppleScript Compiled.tcl`, shows
   its objects, in Hex Fiend or with `osatool tree`
   ([10.9](#109-how-tree-works)).
3. **The framework:** We open the function that handles this part: the
   function that loads the object, that runs the instruction, or that
   compiles the statement. The function says what the bytes mean. It
   also says what the system checks, and what it never reads.
4. **A fact:** We write the fact in the sources of the tool, with the
   name of the function, and in this document.
5. **A test:** The small scripts become probes. Then Apple's own tools
   check what the tool prints for them ([7.1](#71-two-checks)).

Both sides are needed, because each one answers a different question:

* **The compiler shows what is usual:** It writes each statement in one
  form only. So the compiled files say which form a reader can expect
  ([section 4](#4-what-the-compiler-always-writes)). But a compiler
  never writes a jump that ends no block, or a table in a sixth slot.
* **The framework shows what is possible:** Only the code of the loader
  and of the runtime says what the system does with a file that no
  compiler writes
  ([section 5](#5-what-a-file-changed-by-hand-can-do)).

Each step of this loop changed the disassembler or the decompiler:

| What was read, or tested                                                                                                                | What the tool gained                                                                                         | Section                                                         |
|-----------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------|
| the operation of each byte of code (`BCGetOperation`, `BCUndefined`)                                                                    | the table of instructions, the bytes that do nothing, the bytes that stop the run                            | [3.4](#34-instruction-set)                                      |
| how the system runs the code (`UASExecute1`)                                                                                            | a listing that marks the code that is never reached, and an instruction inside another one                   | [5.1](#51-code-that-does-not-run-in-the-order-it-is-read)       |
| the stack and the frames (`TGCStack`, `TUASFrameType`)                                                                                  | a report for each statement that can run with other values than those printed                                | [5.2](#52-code-that-does-not-run-with-the-values-that-are-read) |
| the functions of the compiler, and many small scripts                                                                                   | the shape of compiled code, which the tool uses to rebuild the blocks                                        | [4.1](#41-blocks)                                               |
| what the loader checks and empties (`FasLoad_SanitizeLoadedObject`)                                                                     | a tool that reads a file as the system loads it                                                              | [5.4](#54-handlers-and-script-objects)                          |
| how the compiler finds a value that it knows (`UASConstantFold`)                                                                        | the rule of `text` before a constant, for the word of any application                                        | [1.5](#15-lists-records-and-blocks)                             |
| the token that the lexer gives a word (`TASLexer::CheckIdentifier`)                                                                     | the forms of a reference where `text` and `reference` keep the code of the class                             | [6.2](#62-a-word-that-names-a-property)                         |
| how the compiler finds a word (`TTerminologyContext::FindTermOrCore`, `TASLexer::NextToken`)                                            | the words of an application that keep their code inside its `tell` block                                     | [6.2](#62-a-word-that-names-a-property)                         |
| which of two terms with one name stays (`TTermEntry::ShouldReplaceTerm`), and which elements get a plural name (`TTermEntry::ScanNode`) | the second code of a word, which keeps its raw form, and the plural names of the value types                 | [6.2](#62-a-word-that-names-a-property)                         |
| the longest word, which the lexer also takes after a keyword (`TASLexer::NextToken`)                                                    | a line that is read again as the lexer reads it, and a word that is then written another way                 | [6.2](#62-a-word-that-names-a-property)                         |
| how the lexer makes a code from the characters of a raw form (`rawcode_t::rawcode_t`)                                                   | a raw form that compiles back for every byte that has a character, and a mark for a code with a control byte | [1.6](#16-identifiers)                                          |
| the small scripts, compiled again from the printed source                                                                               | a source that compiles back to the same data                                                                 | [7.1](#71-two-checks)                                           |

## 1. File format

### 1.1 File types

| File                        | What it holds                                                         |
|-----------------------------|-----------------------------------------------------------------------|
| `.scpt`                     | one compiled script                                                   |
| `.scpt`, run-only           | the same, saved with `osacompile -x`: Apple's tools refuse to open it |
| `.scptd`, `.app` (applet)   | a bundle with the script in `Contents/Resources/Scripts/main.scpt`    |
| `.scpt`, JavaScript (JXA)   | no bytecode: the source text itself, in a property list               |
| a file with a resource fork | the script in a resource, as `osacompile -r scpt:128` writes it       |

A bundle can hold more scripts than its main one, and a script can be
inside a file of another kind: see
[1.8](#18-what-holds-a-script).

A run-only script holds the same code and the same values as an editable
script. For every test script of this project, the tool prints the same
source for both, except for the comments: an editable script also keeps
its source ([2.6](#26-the-stored-source)).

A JXA script has no run-only form. For such a script, `osacompile -x`
writes the same bytes as `osacompile`. So a run-only JXA script still
holds its source text.

`decompile` and `disassemble` read each of these files:

* When the path is a folder, the tool treats it as a bundle, and reads
  the file `Contents/Resources/Scripts/main.scpt` inside it. When the
  folder has no such file, or has other scripts, see
  [1.8](#18-what-holds-a-script).
* When the file name is `-`, the tool reads standard input.
* For a JXA script, `decompile` prints the source text, and the options
  have no effect on this text. `disassemble` stops with an error
  message, because there is no bytecode to list.

The source or the listing goes to standard output. The diagnostics go to
standard error.

### 1.2 Start and end

```
 [#!… line]      optional: a file can start with a line for the shell
 "Fasd"          magic
 "UAS "          magic
 "1.10"          version
 "1.10"          second version, when the first one is "1.10" or more
 object          the root object, with every object it holds
 "ascr"          the scripting component that reads the file
 00 01           version of the trailer
 00 0c           size of the trailer, or 00 0d with one byte of padding
 fa de de ad     magic of the trailer
```

A version is four characters. The system compares the four bytes as one
signed 32-bit number. The first version must be greater than `0.97`. The
second version must be at most `1.10`. Each limit is checked on one
version only. So the system accepts a second version that is `0.97` or
less: for example, `1.10` then `0.50`. A first version whose first byte
is `0x80` or more is a negative number, and the system refuses it.

AppleScript 1.0 wrote the version `1.00`, and no second version. The
system accepts this version, and it notes a version below `1.01`
(`TFasLoadTable::Init`). But it no longer reads all the objects of such
a file: see the special values of [1.3](#13-objects).

**The trailer makes the file a compiled script:** The system looks at
the end of a file, not at its start, to know what the file is. A file
is a compiled script when it ends with a trailer: the magic
`fa de de ad`, the version `00 01` and the name of a component. The
system then gives the file to that component. For `ascr`, the component
is AppleScript, which refuses data with another name (`ASLoad`). A file
with no such trailer is plain text for the system: the source of a
script ([5.9](#59-a-file-in-two-languages)).

| At the end of a compiled AppleScript                      | What `osadecompile` does                         |
|-----------------------------------------------------------|--------------------------------------------------|
| the trailer, with any size in it: `00 00`, `00 0d`        | it prints the script                             |
| other bytes between the root object and the trailer       | it prints the script                             |
| two trailers                                              | it prints the script                             |
| no trailer                                                | error -1753: the file is read as text            |
| a trailer with another magic, or with the version `00 02` | error -1753                                      |
| bytes after the trailer                                   | error -1753                                      |
| one more byte before the trailer: a file of odd size      | error -1753                                      |
| a trailer that names `xxxx`                               | `Can't connect to scripting system with that ID` |

So the loader of AppleScript reads the root object, and it does not
read what follows it. It does not use the size that the trailer gives.
The file must have an even size, as for a JXA script.

A JavaScript for Automation (JXA) file has no bytecode. It holds its
source text in a property list:

```
 [#!… line]      optional
 "JsOsaDAS"      magic
 "1.001.00"      version
 property list   the source text is under the key `script`
 [00 …]          padding: the size of the file is even
 "jscr"          the scripting component that reads the file
 00 01           version of the trailer
 00 0d           size of the trailer, with the padding
 fa de de ad     magic of the trailer
```

The size of the trailer says where the property list ends. The tool
reads the text under the key `script`, and it does not read the other
keys. `osadecompile` also reads a file whose property list has other
keys.

A compiler writes this property list in the binary format. The system
reads it with Foundation, which also accepts the XML format and the old
text format. So the tool reads the list with Foundation too. A reader
that accepts only the binary format would refuse some files that the
system runs.

Foundation protects itself against a hostile property list:

* it refuses arrays or dictionaries that are nested more than 512 deep
  (since 2021, so on every macOS that the package supports);
* it refuses a list that contains itself;
* it creates only one object for an object that the list uses many
  times.

The test `a hostile property list in a JXA script` gives such lists to
the tool. When Foundation refuses a list, the tool does not print the
message of Foundation, because this message quotes the file.

The system checks three things when it loads such a file
(`-[JSStorage loadScriptData:modeFlags:resultingScriptID:]`, in
JavaScriptOSA.framework):

* **The component:** The trailer must name the component `jscr`. The
  system removes the trailer, and it reads what is before it. The
  trailer alone decides which component reads a file: the first bytes
  of the file do not
  ([5.9](#59-a-file-in-two-languages)).
* **The versions:** After the magic `JsOsaDAS`, each version is four
  bytes. The system reads the four bytes as one number, whose last byte
  is the most significant. The first version must be `1.00` or more:
  with `0.00`, the system stops with error -1758. The second version
  must be `1.00` or less: with `2.00` or with `1.01`, the system stops
  with error -1759. In this order, `0.99` is more than `1.00`. So the
  system accepts `0.99` as the first version, and it refuses `0.99` as
  the second version.
* **No magic:** The data does not need the magic `JsOsaDAS`. The system
  reads data that starts with `bplist00` as the property list. It reads
  any other data as the source text itself, in UTF-8. Data of 16 bytes
  or less is never read as a file with the magic.

The system also needs a file of even size. More exactly, the part of
the file after the `#!` line must have an even size: with an odd size,
`osadecompile` stops with error -1753.

The tool reads a file whose trailer names `jscr` in the same three
forms: with the magic, as a property list alone, and as a source text
alone. It reads more files than the system in three ways:

* It does not check the versions, or the version of the trailer. So it
  prints the source of a file that the system refuses for its versions.
* It accepts a file whose size is odd.
* It also reads a file that starts with the magic `JsOsaDAS` when the
  trailer names another component.

These rules were read in the framework. Then they were checked with
`osadecompile`, on files that were made by hand. Among the limits of
[10.5](#105-limits), only the size of the file (64 MiB) applies to a
JXA file.

### 1.3 Objects

After the versions, the file is one tree of objects. Each object starts
with a header of five bytes:

```
 ┌────────┬─────────────┬─────────────┬──────────────────┐
 │  kind  │  reference  │    size     │  body …          │
 │ 1 byte │   2 bytes   │   2 bytes   │                  │
 └────────┴─────────────┴─────────────┴──────────────────┘
```

* **kind:** what the object is.
* **reference:** the number that other objects use to point to this
  object. It is a signed 16-bit number.
* **size:** a size, a count, or the value itself for a small object.

Numbers are stored with the most significant byte first (big-endian).

|  Kind | Object           | Body                                                              |
|------:|------------------|-------------------------------------------------------------------|
|     1 | nil              | none; in a file of AppleScript 1.0, a special value: see below    |
|     2 | list             | a chain of cells: see below                                       |
|     3 | short integer    | none: the value is in the header, as a signed 16-bit number       |
| 4, 14 | value block      | one byte for the class, then references                           |
|     6 | record           | a chain of bindings: see below                                    |
|     7 | long integer     | 4 bytes                                                           |
|     8 | real             | 8 bytes                                                           |
|     9 | boolean          | none: the low byte of the header says true or false               |
|    10 | code identifier  | four-character codes: a class, a property, an event               |
|    11 | user identifier  | a name of the script: a key and the name as it was typed          |
|    12 | styled text      | the text in MacRoman bytes, then a style table: see below         |
|    13 | statement        | a piece of the stored source: a kind, a start, an end, references |
|    15 | data block       | one byte for the class, then bytes                                |
|    16 | pointer block    | references, with no class                                         |
|    17 | byte string      | bytes: a name, a text in UTF-16, an old text, or bytecode         |
|    18 | long data block  | a data block with a size of 4 bytes                               |
|    19 | long byte string | a byte string with a size of 4 bytes                              |

What the **size** of the header holds depends on the kind:

| Kind   | Size                                                              |
|--------|-------------------------------------------------------------------|
| 1      | 0; 4 for a special value of AppleScript 1.0                       |
| 2      | 0 for the empty list, 2 for a cell                                |
| 3, 9   | the value                                                         |
| 4, 14  | the number of references: the byte of the class is not counted    |
| 6      | 0 for the empty record, 3 for a binding                           |
| 7      | 4: a signed 32-bit number follows                                 |
| 8      | 8: a 64-bit floating-point number follows                         |
| 10, 11 | the number of bytes after the first byte of the body              |
| 12     | the number of bytes of the body                                   |
| 13     | the number of references: the 7 bytes before them are not counted |
| 15     | the number of bytes after the byte of the class                   |
| 16     | the number of references                                          |
| 17     | the number of bytes                                               |
| 18, 19 | not read by the tool: the size is 4 bytes in the body             |

The tool refuses another size for the kinds 1, 2, 6, 7 and 8. The body
of a statement and the body of a long block start as follows:

```
 statement          tag     type     start    end      references …
                    1 byte  2 bytes  2 bytes  2 bytes  2 bytes each
 long data block    class   size     bytes …
                    1 byte  4 bytes
 long byte string   size     bytes …
                    4 bytes
```

A **styled text** (kind 12) is not the form of a text in a current
script. A current compiler stores a text as a value block of class 177,
with the text in UTF-16 ([1.5](#15-lists-records-and-blocks)). Kind 12
has two uses:

* Old versions of Script Editor stored a text in this form, with its
  styles. The style table is a count, then 20 bytes for each style.
* A current compiler stores the bytes of a comment in this form
  ([2.6](#26-the-stored-source)). The style table is then empty: a count
  of 0. A character that MacRoman does not have is stored as `?`.

The body of a styled text has two parts, each one after its length:

```
 length    text in MacRoman    length    count     styles
 2 bytes                       2 bytes   2 bytes   20 bytes each
```

The second length is the size of the style table, with its count. The
count is big-endian. The system also accepts a count whose two bytes
are in the other order, when only that order gives the size of the
table.

A **special value of AppleScript 1.0** is an object of kind 1 with a
size of 4. The runtime has values that are numbers, not objects: nil
is 0, false is `0x79`, true is `0x7a`. AppleScript 1.0 wrote two more
of them as they were in memory, in four bytes: the number of the value,
three bits to the left, and the tag 1.

```
 01 fffd 0004 000003d9      kind 1, reference -3, size 4, the word

 000001d1 = 58 << 3 | 1     the name of the run handler
 000003d9 = 123 << 3 | 1    no value: the parent of a script that has no `property parent`
```

The runtime of today has the same two numbers, with four bits for the
tag. `UASCompileTopLevel` and `UASExecute` use `0x3a2` for the run
handler, and `ASStore` puts `0x7b2` in the parent of a script before it
writes the script. But a later compiler writes other objects in the
file:

| Value                       | AppleScript 1.0       | A later compiler                           |
|-----------------------------|-----------------------|--------------------------------------------|
| the name of the run handler | the special value 58  | the event `aevt` `oapp`, a code identifier |
| no parent                   | the special value 123 | a value block of class 15 with no slot     |

The system no longer reads this form. `LoadObjectBody` wants a size of
0 for kind 1, and `osadecompile` answers `errAECorruptData (-1702)` for
a script of AppleScript 1.0. The tool reads the form in a file whose
version is below `1.01`, and it refuses the form in any other file, as
the system does. It refuses a word with another tag. The two numbers
come from one script, compiled by AppleScript 1.0 on System 7.1:
`Tests/testdata/forks/hello-1.0.scpt`. Another number is read, and it
has no meaning for the tool: a handler with such a name is printed as
`handler`.

`osatool tree` shows the value, with a note:

```
 00000024    9    [3] parent: nil #-3: special value 123 (no value)
 00000029    4      Special value: 123 (no value)
                    Note: the system refuses this file: it no longer reads a special value of AppleScript 1.0
```

### 1.4 References

An object is written once. When the same object is used again, the file
holds only its reference. In this way, several objects can share one
value, and a script object can point back to its enclosing script.

```
 root script (reference 0) ──▶ table ──▶ script object "helper"
        ▲                                        │
        └──────────────── reference 0 ───────────┘
```

A script object points back in two places: slot 3 of its wrapper holds
its parent, and slot 0 of its table holds the table of its enclosing
script ([2.1](#21-tables)).

* The root object has reference 0.
* The loader remembers the objects that it has loaded, each one under
  its reference. It remembers a container **before** it loads the
  children of that container. So a child can point back to its
  container, and the graph of objects can have loops.
* The loader does not remember every kind of object.
  * It remembers a list cell, a record binding, a block, a real, a text,
    a statement and a byte string.
  * It does not remember nil, an integer, a boolean, an identifier, the
    empty list or the empty record. A reference to one of these objects
    finds nothing, and the loader then reads the next object of the file
    in its place. So `osadecompile` refuses a file where two items of a
    list have the reference of one short integer.
* When an object does not have the reference that the loader expects,
  the loader does not stop. It uses nil in place of the missing object,
  and it keeps the header for the next object that it reads. It stops at
  the sixth such mismatch.

A reference can be negative. In the compiled scripts of this project,
slot 1 of the root holds the reference -1, and the object that follows
is nil with that reference: `01 ff ff 00 00`. The tool remembers no
object under a negative reference: such a reference always reads the
next object of the file.

### 1.5 Lists, records and blocks

```
 list      cell [head][tail] ──▶ cell [head][tail] ──▶ …
 record    binding [key][value][next] ──▶ binding [key][value][next] ──▶ …
 block     [reference][reference][reference] …
```

Each cell and each binding is one object of the file. A tail that is not
a list is an object inside the last cell. In the same way, a next part
that is not a record is an object inside the last binding.

The first byte of a **value block** is its class. The references that
follow are its slots, numbered from 1: slot 0 holds no reference. These
classes matter here:

|  Class | What it is                                             | Slots that the system reads |
|-------:|--------------------------------------------------------|-----------------------------|
|      0 | the block of items of a list of class 4                |                             |
|      4 | a list given as a count and a block of items           | count, items                |
|     15 | a script, or a script object                           | 0 to 4                      |
| 16, 17 | a function                                             | 0 to 7                      |
|     19 | `it`                                                   |                             |
|     20 | `a reference to …`: slot 1 holds a stored reference    |                             |
|     25 | a stored reference; also the line `use application id` |                             |
|    123 | a parameter with a type or a default value             | 0 to 3                      |
|    177 | a text: slot 1 holds a byte string, the text in UTF-16 |                             |

**Two kinds of list:** The language has two lists, and the file keeps
them apart. A list in braces is a vector. A list in square brackets is
a linked list:

| Source   | In the code  | As a stored value                               |
|----------|--------------|-------------------------------------------------|
| `{a, b}` | `MakeVector` | a value block of class 4: a count and items     |
| `[a, b]` | `MakeList`   | a list: a chain of cells, `[]` is the empty one |

`osadecompile` prints each list with its own brackets, and so does the
tool. A pattern of parameters has one form only: `on f([a, b])` and
`on f({a, b})` compile to the same function, with a block of class 4
([2.3](#23-parameters)).

**More places than items:** The compiler writes the block of items of
a list of class 4 with one place for each item. A script that runs
gives a list more places than items when the list grows, and a script
that is saved after a run keeps that block. In the scripts that were
read, a list of 2, 7 or 8 items that a run made has a block of 16
places:

```
 {"a", "b"}, from the compiler      class 4:  count 2,  a block of 2 places
 {"a", "b"}, after a run            class 4:  count 2,  a block of 16 places
```

The count says which places hold an item. The other places hold `nil`,
and they are not items of the list. The tool reads the items up to the
count. When the count is larger than the number of places, in a damaged
file, the tool reads every place.

Class 25 and six other classes are **stored references:** a reference
that the file holds as a value, not as code. Slot 1 holds the
container. The next slots hold what the reference asks of the
container.

| Class | Source                | Also stores                                           |
|------:|-----------------------|-------------------------------------------------------|
|    21 | `name of x`           |                                                       |
|    22 | `every item of x`     | the line `use scripting additions`                    |
|    23 | `some item of x`      |                                                       |
|    24 | `item 3 of x`         | a script library, a framework, or a class by its name |
|    25 | `window id 7 of x`    | the line `use application id "…"`                     |
|    27 | `items 1 thru 2 of x` |                                                       |
|    32 | `middle item of x`    |                                                       |

The class of a stored reference is the byte of the `MakeObjectAlias`
instruction of the same form, minus 23 ([3.4](#34-instruction-set)).
The reference has one slot for each value that the instruction takes
(`_UASScriptSize`):

| Class | Form     | Slots                                                    |
|-------|----------|----------------------------------------------------------|
| 21    | property | 1: the container, 2: the property                        |
| 22    | every    | 1: the container, 2: the class                           |
| 23    | some     | 1: the container, 2: the class                           |
| 24    | index    | 1: the container, 2: the class, 3: the index or the name |
| 25    | key      | 1: the container, 2: the class, 3: the key, 4: the form  |
| 27    | range    | 1: the container, 2: the class, 3 and 4: the two ends    |
| 32    | middle   | 1: the container, 2: the class                           |

Class 25 is the stored reference of the key form: `window id 7 of x`,
`window named "a" of x`. Slot 4 holds the constant of the form, as the
instruction takes it: `'kfrm' 'ID  '` or `'kfrm' 'name'`. It also
stores the line `use application id "…"` ([2.1](#21-tables)).

The compiler makes these objects with `UASPushValue`. This function
takes the class and the number of slots, with slot 0. It fills the
slots from the stack, and the value that was pushed first goes to
slot 1. For class 25, `UASPushPrimitiveFromKeyedElement` pushes the
container, the class, the key and the form, and then it calls
`UASPushValue(25, 5)`. The table of `_UASScriptSize` has the same
numbers: 3 for the classes 21, 22, 23 and 32, 4 for class 24, 5 for
the classes 25 and 27.

The compiler writes a stored reference, in place of code, in these
cases:

| Source                                                       | Stored as                                                  |
|--------------------------------------------------------------|------------------------------------------------------------|
| `property r : a reference to q`                              | the value of the entry: class 20 around the reference      |
| `class of "x"`, `class of 5`, `class of current application` | a literal of the function: class 21, with `pcls` in slot 2 |
| `property parent : class "NSObject"`                         | class 20 around class 24, in slot 3 of the wrapper         |
| a `use` line                                                 | class 20 around class 22, 24 or 25: see [2.1](#21-tables)  |

Slot 1 holds the container. It is not always a plain value:

| Source                       | Slot 1                                                      |
|------------------------------|-------------------------------------------------------------|
| `a reference to p`           | the wrapper of the script that has the property `p`         |
| `a reference to p of inner`  | the wrapper of the script object `inner`                    |
| `a reference to item 1 of p` | the value of the property `p`: the same object, not a copy  |
| `a reference to window id 3` | the wrapper of the script that has the reference            |
| `class of "x"`               | the text `x`                                                |
| `class "NSObject"`           | `current application`; slot 2 is `pcls`, slot 3 is the name |

In slot 2, a property with a name of the script is a user identifier:
`alpha of x`.

The case of `class of "x"` is wider than the word `class`. The compiler
writes this stored reference for a word that names a class, before `of`
and a constant. It writes code for a word that names a property, and
when the container is not a constant.

| Source                                         | What the compiler writes              |
|------------------------------------------------|---------------------------------------|
| `class of "x"`                                 | class 21, with `pcls` in slot 2       |
| `text of "x"`                                  | class 21, with `ctxt` in slot 2       |
| `string of "x"`, `month of "x"`, `item of "x"` | class 21, with the class in slot 2    |
| `rich text of "x"`, inside a `tell` for Mail   | class 21, with `ctxt` in slot 2       |
| `text of text of "x"`                          | class 21, with class 21 in slot 1     |
| `name of "x"`, `length of "x"`                 | code: `MakeObjectAlias`, a property   |
| `«property ctxt» of "x"`                       | code: `MakeObjectAlias`, a property   |
| `every text of "x"`, `styled text of "x"`      | code: `MakeObjectAlias`, every object |
| `text of x`, `text of {1, 2}`, `text of me`    | code: `MakeObjectAlias`, every object |

The function is `UASComponent_ConstantFold`. Before the compiler makes
code for an expression, it asks whether it knows the value already
(`UASCompileCommand` calls `UASConstantFoldExpression`). For `X of Y`,
it works in three steps:

1. It asks for the value of `Y` (`UASConstantFold`). When `Y` has no
   value there, it stops, and the compiler makes code.
2. It asks for the value of `X`, with the value of `Y` as its
   container.
3. When the value of `X` is a class, it makes the stored reference:
   `UASPushValue(21, 3)`, with the value of `Y` in slot 1 and the class
   in slot 2.

`X` is a class when the dictionary declares its word as a class: a
word of the language, or a word of an application. A word that names a
property is another kind of expression, which has no value there. The
word `every` makes another kind too.

A constant is an expression for which `UASConstantFold` gives a value:

| Expression                                                       | Function                                   | Its value                               |
|------------------------------------------------------------------|--------------------------------------------|-----------------------------------------|
| a text, a number, `true`, `missing value`, `current application` | `UASLiteral_ConstantFold`                  | the value itself                        |
| the name of a class, an enumerator: `string`, `January`, `yes`   | `UASLiteral_ConstantFold`                  | the value itself                        |
| `-5`, `-1.5`                                                     | `UASNegate_ConstantFold`                   | the number with the other sign          |
| `("abc")`                                                        | `UASComment_ConstantFold`                  | the value of the expression inside      |
| `class of "x"`, `text of "x"`                                    | `UASComponent_ConstantFold`                | the stored reference of the steps above |
| `application "Finder"`, `application "/path/Finder.app"`         | `UASIndexedElementExpression_ConstantFold` | the application                         |
| `date "…"`, `alias "…"`, `POSIX file "/tmp"`                     | `UASIndexedElementExpression_ConstantFold` | raw data                                |
| `application id "com.apple.finder"`                              | `UASKeyedElementExpression_ConstantFold`   | the application                         |
| `character id 65`, `string id 65`, `Unicode text id 65`          | `UASKeyedElementExpression_ConstantFold`   | the text of that character              |

Every other expression has no value (`UASCommand_ConstantFold`): a
variable, `me`, `it`, `AppleScript`, `result`, `pi`, a list, a record,
a call, `every text of "x"`. An object that is given by an index, a
name or an identifier has a value only when its index has one, and
when the system can make a value from it. `item 1 of "abc"` has none:
it stays a reference (`UASPushPrimitiveFromIndexedElement`).
`character id {72, 105}` has none, because a list has none.
`UASNegate_ConstantFold` changes the sign of a number only. For any
other value it gives the value itself, so `class of -"abc"` is stored
as `class of "abc"`.

An expression can have a value as a container and still be code where
it stands alone. `UASCompileCommand` asks with a flag, and with it an
object that is given by an index or by a name is stored as a value in
two cases only: an application with a name that is no path, and a date
with a text. So `character id 65`, `application id "com.apple.finder"`
and `POSIX file "/tmp"` are code alone, and constants before `of`:
`text of character id 65` is stored as `text of "A"`. In that code, the
compiler writes `me` as the container when the object has a value, and
`it` when it has none (`UASObjectAliasExpression_CompileLocal`,
[4.10](#410-values-that-the-compiler-stores-in-another-form)).
[6.2](#62-a-word-that-names-a-property) says what the tool prints for
`text` before a constant.

The tool prints a wrapper by the name of its script object. For the
script that holds the reference, it prints no container:
`a reference to p`. It prints the value of a property by the name of
that property: `a reference to item 1 of p`.

An application is the exception. With a plain name and nothing after
it, the compiler stores the application itself, and no reference. So a
reference to an application with a plain name had `of me` in the
source, and the tool prints it
([4.10](#410-values-that-the-compiler-stores-in-another-form)):

| Source                                             | The value of the property           |
|----------------------------------------------------|-------------------------------------|
| `a reference to application "Finder"`              | the application: no reference       |
| `a reference to application "Finder" of me`        | class 24, with the script in slot 1 |
| `a reference to application "/path/Finder.app"`    | class 24, with the script in slot 1 |
| `a reference to application id "com.apple.finder"` | class 25, with the script in slot 1 |

The first byte of a **data block** is also its class. Bytes follow it,
not references:

| Class | Bytes                                                              |
|------:|--------------------------------------------------------------------|
|     0 | a byte string                                                      |
|     2 | a special value of the runtime: 0 nil, `0x79` false, `0x7a` true   |
|     6 | an integer, up to 64 bits                                          |
|     8 | an Apple event descriptor: see below                               |
|    11 | a constant: a code of four characters, or of eight (class, member) |
|    13 | raw data: `«data …»` in the source                                 |
|   177 | a Unicode text                                                     |

The first four bytes of raw data (class 13) are its type, and the other
bytes are its content: the bytes of `«data scpt…»` start with `scpt`.
The type is a code, and the tool prints it as one
([1.6](#16-identifiers)): the bytes `63 61 66 8e 00 ce` are
`«data café00CE»`. No compiler writes raw data of fewer than four
bytes, and no source compiles to it: the tool prints such a block with
the type `****` and all its bytes as content.

An application, an alias or a date is stored as a descriptor (class 8):

```
 offset   0    82 bytes
         82    4 bytes     the creator code of the application, or zero
         86    4 bytes
         90    4 bytes     the type: 'alis', 'ldt ', …
         94    …           the content
```

The system finds an application with its name and with this creator
code (`UASPushApplicationFromNameAndSignature`): see
[5.5](#55-targets).

The content of a date (`'ldt '`) is 8 bytes: a signed 64-bit number,
with the most significant byte first. It is the number of seconds since
1 January 1904, 00:00.

The system uses two calendars. A day before 15 October 1582 is a date
of the Julian calendar, and a later day is a date of the Gregorian
calendar. So these two numbers are one day apart:

```
 -10136534400     Thursday, 4 October 1582, 00:00
 -10136448000     Friday, 15 October 1582, 00:00
```

The tool also reads raw data of type `ldt ` with 8 bytes of content as
a date.

### 1.6 Identifiers

A name that the script defines (a variable, a handler, a property) is a
**user identifier**. The file stores it in two forms:

```
 marker 48 | length | key "totalcount" | length | value "totalCount"
```

The marker is one byte. Each length is 2 bytes, and the tool refuses a
length of 256 or more. The two names are UTF-8 text.

The system refuses such a length too, with the error -1702
(`FasLoadUserIdentifier`): it keeps a name as a string with one byte
for its length. And the compiler never writes one. It accepts a name
of 255 bytes between bars, and of 251 bytes without bars. For a
longer name it answers `Way too long, dude. (-2742)`
(`TASFlexTokenizer::CurrentTokenString`).

The key is the name in lower case. The value is the name as the author
typed it. When the value is empty, the key is the name. The system
makes the key with `tolower` on each byte of the name, so only the
ASCII letters change. A name in another alphabet is its own key.

**The system identifies the name by its key** (`FasLoadUserIdentifier`
gives both forms to `UASInternUserIdentifier`). Two identifiers with the
same key are the same variable, or the same handler, even when their
values differ.

A name between bars keeps its letters in the key: the compiler stores
`|Foo|` with the key `Foo` and no value. So the same letters can be two
names:

```
 Foo        key "foo", value "Foo"
 |Foo|      key "Foo", no value
```

A call reaches a handler only when the two keys are the same bytes:

```applescript
my joinparts(x)     -- with `on joinParts(x)`: one key, `joinparts`
my foo(x)           -- with `on |Foo|(x)`: two keys, error -1708
my |Foo|(x)         -- with `on Foo(x)`: two keys, error -1708
```

It is the same for what a script declares: `property Foo` and
`property |Foo|` are two properties, and `on Hand()` and `on |Hand|()`
are two handlers.

Inside one handler, the compiler does more before it writes the file.
It takes two names for one name when only the case of the letters A to
Z differs, with or without bars, and it writes the identifier of the
first one in the code. It changes no other letter, and it does not put
an accent in another form:

```
 total, Total, |TOTAL|      one variable
 |é|, |É|                   two variables
 |é|, |é|                   two variables, when the second is `e` and an accent (U+0301)
 |k|, |K|                   two variables, when the second is the kelvin sign (U+212A)
```

The compiler does this for the name in a call too:

```applescript
on run
    return (my |Hand|("x")) & (my Hand("y"))    -- "barsxbarsy"
end run

on Hand(x)
    return "plain" & x
end Hand

on |Hand|(x)
    return "bars" & x
end |Hand|
```

The code of the run handler has the key `Hand` for the two calls. The
stored source ([2.6](#26-the-stored-source)) keeps each name as it was
typed, so Apple's tools print `my Hand("y")` for a call that runs
`|Hand|`. The tool prints the name that the code has: `my |Hand|("y")`.

**How the tool shows a name:** The tool has one name for an identifier:
its value, or its key when the value is empty. A name whose key has a
capital letter A to Z is a name between bars. The tool prints it between
bars in every place, and the compiler then makes the same key again
([7.4](#74-how-the-source-must-be-written)).

A file can store `Foo` in the two forms above. The two identifiers
would be shown with the same letters. So the tool shows the one without
bars by its key:

```applescript
property foo : "p"      -- the source had `property Foo`
property |Foo| : "q"
```

For this, the parser notes each key that has a capital letter. When
such a key is also the value of another identifier, the parser reads
the file a second time, and it shows that identifier by its key.

These facts were checked with `osascript` and `osadecompile`, on small
scripts that only build text.

A word of a dictionary is a **code identifier:** `'pnam'` for `name`.
The name of a command is an event. The body of a code identifier starts
with one byte, which gives its form:

| Form   | After this byte                      | Size |
|--------|--------------------------------------|------|
| 10, 47 | one code                             | 4    |
| 11     | two codes: a class, then a member    | 8    |
| 46     | an event: six fields of 4 bytes each | 24   |

The first two fields of an event are the event class and the event
identifier. The file stores the six fields in the order 1, 2, 3, 4, 6,
5.

The four other fields describe the command as its dictionary does. When
the source names the command by its code, the compiler has no
dictionary, and it writes the same four values every time:

```
 in the source                       field 3   field 4      field 5   field 6
 «event emalcpma»                    '****'    0            '****'    0x9000
 perform mail action with messages   'null'    0xffff8000   '****'    0
```

Fields 3 and 4 are the type and the flags of the reply. Fields 5 and 6
are the type and the flags of the direct parameter. The flags are those
of an old dictionary, an `aete` resource: the header
`AEUserTermTypes.h` names each bit. In the dictionary, the flags have
16 bits, and the compiler stores them with their sign. So bit 15
(`0x8000`), which says that the value is optional, is stored as
`0xffff8000`.

One bit changes how the compiler reads the source. In the flags of the
reply, bit 12 (`0x1000`) marks a **tight-binding function**
(`kAEUTTightBindingFunction`). After the word of such a command, the
compiler reads one term, and not a whole expression
([7.4](#74-how-the-source-must-be-written)):

```
 in the source      field 3   field 4      field 5   field 6
 ASCII character    'TEXT'    0x00001000   'shor'    0
 do shell script    'TEXT'    0xffff8000   'TEXT'    0
```

A code is four bytes in the MacRoman encoding. A byte from `0x80` to
`0xff` is a MacRoman letter: the bytes `63 61 66 8e` are the code
`café`. In a raw form, the tool prints such a byte as its letter:
`«class café»`.

The compiler reads a raw form the same way. Its lexer converts the
characters of the code to MacRoman (`rawcode_t::rawcode_t`, with
`CFStringGetBytes`). Each character is one byte, whatever it is: a
space, a line end, a control character and `»` too. A character that
MacRoman does not have is the byte `?`, and a code with a character
too few or too many is refused. The compiler was asked, compile only,
for each of the 256 bytes in a class, in a property, in the two halves
of a constant, in the two halves of an event and in the type of a data
literal. Each byte is read as itself. So the raw form that the tool
prints compiles back to the code:

```
 61 c8 62 63    «class a»bc»
 61 ca 62 63    «class a bc»      with a no-break space
```

**A control byte:** A code can hold a byte below `0x20`, or `0x7f`.
Microsoft Office gives such codes to its enumerators: a script that
tells PowerPoint has a constant of the enumeration `pSEL` with the
bytes `00 ce 00 03`. The compiler has no escape for such a byte. It
reads only the byte itself, and it refuses a number in its place.
`osadecompile` prints the byte itself. The tool prints no control
character ([5.7](#57-characters-that-hide-text)), so it prints the
whole code in hexadecimal, after `0x`:

```
 70 53 45 4c 00 ce 00 03    «constant pSEL0x00ce0003»
 61 00 62 63                «class 0x61006263»
```

This text does not compile. The code in hexadecimal is a placeholder
of the tool, like the placeholder of a character in a name. In the
tokens of the source it has the kind `mark`, and the text around it has
the kind `raw` ([10.3](#103-how-decompile-works)). `decompile` tells
it, with the codes:

```
note: 1 code has a control byte (0x00ce0003): it is printed in hexadecimal, a form that the compiler does not read, so the printed source does not compile
```

When a dictionary has a word for the code, the tool prints the word,
and the source compiles: `with icon stop` of Standard Additions is the
constant `stic` with the bytes `00 00 00 00`.

**A constant that starts with zero bytes:** The compiler was also asked
for each of the 256 bytes as the first character of a constant. With
the byte 0 there, it stores a constant of form 11 whose first byte is
zero. The tool kept a constant as one number, without its form, and it
took the size of the code from the number. So it read eight bytes that
start with zero bytes as a shorter code:

```
 form 11    00 00 00 00 41 42 43 44    was «class ABCD»
 form 11    00 65 73 74 41 42 43 44    was «constant 65737441424344»
```

The first text is a class, so it compiled to another file. The second
text is a form that the compiler does not read.

The model of the file now keeps the count of the bytes of a constant
(`StoredCode`). Form 11 is always two codes, and the code with the zero
byte is printed in hexadecimal, like any code with a control byte:
`«constant 0x00000000ABCD»`, `«constant 0x00657374ABCD»`. The
listing shows two digits for each byte:
`constant(0x0000000041424344)` for eight bytes, and
`constant(0x41424344)` for four. The outline that the tests compare
tells the two apart too. A data block of the class of constants can
have another size than 4 or 8. No compiler writes one. The tool prints
its bytes in the form `«constant 4142434445»`, which does not compile.

### 1.7 What the loader checks

| The loader checks                                      | The loader does not check                             |
|--------------------------------------------------------|-------------------------------------------------------|
| the magic and the versions                             | that a block has the size that its class needs        |
| that a size does not go past the end of the file       | that the two forms of an identifier are the same name |
| the kind of each object                                | that a function holds code that a compiler wrote      |
| the reference of each object, up to the sixth mismatch | that a jump leads to the start of an instruction      |

The loader makes the object of a value block with the size of its class
at least (`FasLoadValueBlock`, `_UASScriptSize`). The system then reads
only the slots of that class. So a slot that the file does not store is
empty, and a slot that the class does not have is never read
([5.4](#54-handlers-and-script-objects)).

[Section 5](#5-what-a-file-changed-by-hand-can-do) lists what a file can
do because these checks are missing.

### 1.8 What holds a script

A reader is often given something that is not one compiled script. The
tool finds every compiled script in what it is given, and it gives a
name to each one:

| What is given                           | Where a script is                       | Its name                              |
|-----------------------------------------|-----------------------------------------|---------------------------------------|
| a compiled script                       | the data of the file                    | `.`                                   |
| a bundle (`.scptd`, `.app`), any folder | each file under the folder              | the path of the file, from the folder |
| a file with a resource fork             | each resource of the fork               | `..namedfork/rsrc/scpt:128`           |
| a resource file (`applet.rsrc`)         | each resource                           | `scpt:128`                            |
| an AppleDouble file (`._Demo.scpt`)     | each resource of the fork that it holds | `scpt:128`                            |
| an AppleSingle file, a MacBinary file   | its data fork, and each resource        | `data`, `scpt:128`                    |
| other data: a program, a property list  | where the bytes of a script are         | `0x1f40`: where the script starts     |

`..namedfork/rsrc` is the path that the system has for the resource fork
of a file. A name can have several of these parts:
`Contents/MacOS/applet/..namedfork/rsrc/scpt:128` is a resource of the
fork of a file of a folder.

```sh
osatool list Demo.app
```

```
* AppleScript     12722  Contents/Resources/Scripts/main.scpt
  AppleScript       402  Contents/Resources/Script Libraries/Tools.scpt
  JavaScript        128  Contents/Resources/Scripts/helper.scpt
```

A line of `list` has the language of the script, its size in bytes and
its name. The star marks the script that `decompile` and `disassemble`
read when no name is given.

`list` prints a line as soon as its script is found: the search of a
large folder is long ([A folder](#a-folder)), and its first scripts are
known at once. So the lines of a folder come in the order in which the
scripts are found, and this order can change from one run to the next.
With `--sort`, they come in the order of the names, byte by byte, and
still before the end of the search. The main script is the first line
in the two cases. No line depends on the lines after it: the size has a
column of 8 characters, and a larger size makes its line longer.

**A script is known by its bytes:** The name of a file and the type of a
resource say nothing. Data is a script when it starts with the magic of
a compiled AppleScript or of a JXA script, after an optional `#!` line,
or when its trailer names the JavaScript component
([1.2](#12-start-and-end)). This is what `decompile` reads. So a text
file named `main.scpt` is not listed, and a compiled script with no
extension is.

**Which script is read:**

* `--script <name>` reads the script with this name.
* `--all` reads every script, one after the other: see below.
* With no name, the tool reads the main script: the data of a file, or
  the file `Contents/Resources/Scripts/main.scpt` of a folder. This is
  also what the system reads.
* When there is no main script and only one script, the tool reads that
  script. A note says so. An AppleScriptObjC application made with Xcode
  keeps its scripts in `Contents/Resources/Scripts`, with no `main.scpt`.
* When there is no main script and several scripts, the tool reads
  nothing. The error names the scripts, and `--script` chooses one.
* A note names each script beside the one that is read:

```
note: the file also holds 1 compiled script that is not read: ..namedfork/rsrc/scpt:128 (--script <name> reads it)
```

A note or an error gives five names at most. `list` prints every name.

**Every script:** With `--all`, `decompile`, `disassemble` and `tree`
read each script that `list` prints, in the order of `list --sort`:

```sh
osatool decompile --all Demo.app
```

```
==> Contents/Resources/Scripts/main.scpt <==
on run
    greet("world")
end run

==> Contents/Resources/Script Libraries/Tools.scpt <==
on greet(who)
    return "Hello, " & who
end greet
```

* A line with the name of a script comes before what is printed for
  it, and an empty line is between two scripts. A file whose data is
  one script has one name: `.`.
* What the tool tells of a script on standard error starts with the
  name of the script:
  `Contents/Resources/Scripts/main.scpt: note: 2 comments are printed …`.
* A script that cannot be processed does not stop the next ones. Its
  error is written, and the exit status is then 1. `disassemble` gives
  such an error for a JXA script, which has no bytecode.
* `--all` leaves out nothing of what the command reads without it. The
  main script of a folder is read when it is not a compiled script, and
  so is a file that holds no script. The command says what is wrong
  with them.
* With `--json`, `disassemble` and `tree` write one document for all
  the scripts. Each script has its `name`, then the keys of the
  document of one script ([10.2](#102-how-disassemble-works),
  [10.9](#109-how-tree-works)), without `schema_version`:

```json
{
  "schema_version": 1,
  "scripts": [
    {
      "name": "Contents/Resources/Scripts/main.scpt",
      "fas_version": "1.10",
      "functions": []
    }
  ]
}
```

A name is text of the file system or of a resource map, which anyone
can write. In a note, and in what `list` and `--all` print in a
terminal, a character that changes how the text around it is shown is
printed as a mark ([5.7](#57-characters-that-hide-text)).

#### A resource fork

A file of the classic Mac OS has two forks. The data fork is what every
other system calls the file. The resource fork holds resources: blocks
of data, each with a type of four characters and a number. A compiled
script was first kept there, as the resource `scpt` 128. `osacompile`
still writes this form:

```sh
osacompile -r scpt:128 -o forked.scpt source.applescript
```

The file `forked.scpt` then has no data, and its fork holds the script.
The fork is a resource file:

```
header     where the data and the map are, and their sizes
data       for each resource: its size, then its bytes
map        the list of the types; for each type, a list of references
           (the number of a resource, its name, where its data is);
           the names
```

Every number has its high byte first. The comment of `ResourceFile` in
`Sources/Forks` has the layout byte by byte.

This is what `osadecompile` answers for such a file. It was tried on
macOS 27:

| The file                                                         | `osadecompile`                                        |
|------------------------------------------------------------------|-------------------------------------------------------|
| no data, and the resource `scpt` 128 (AppleScript or JXA)        | `errOSADataFormatObsolete (-1758)`                    |
| a compiled script as its data, and the resource `scpt` 128       | the same error: the script of the data is not printed |
| a script in a resource with another number, or with another type | the data is printed: the resource is not seen         |

So one resource is enough to make `osadecompile` refuse a file whose
data is a compiled script. This document does not say whether the system
still runs such a file: it was not tried.

The tool reads the resources of the fork of the file that it is given,
and it also reads the fork when the data is a script. A resource that is
a script is found whatever its type and its number are.

* A resource can be stored compressed (bit 0 of its attributes). The
  tool does not expand it, and does not search it.
* A map can give the same list of references to every type. A small
  file would then have thousands of millions of resources. The tool
  reads 65,536 references, and a note says that the search stopped.
* A map can name one resource twice. The tool gives its script once.
* A map can give one type and one number to two resources. The first
  one keeps the name, as the system reads the first one. The next ones
  get their rank, so that `--script` can read each of them: `scpt:128:2`.

#### A resource file and an AppleDouble file

The bytes of a resource fork are also found as the data of a file:

* **A resource file:** An applet has one, `Contents/Resources/applet.rsrc`.
  Today it holds only the size of the window of the applet. The tool
  reads any file that is laid out as a resource file.
* **An AppleDouble file:** A volume or an archive that has no resource
  forks keeps the fork of a file in a second file. macOS names it `._`
  and the name of the file. An archive made by the Finder or by `ditto`
  has it in the folder `__MACOSX`. This second file starts with the
  magic `00 05 16 07`, then it has a list of parts: the Finder
  information, and the resource fork. An AppleSingle file (magic
  `00 05 16 00`) holds the data fork too.
* **A MacBinary file:** It holds the two forks of a file of the classic
  Mac OS, and what the Finder knew of the file, as one stream of bytes.
  Its name often ends with `.bin`. It starts with a header of 128
  bytes: the name of the file, its type and its creator, and the sizes
  of the two forks. Then come the data fork and the resource fork, each
  one in blocks of 128 bytes. The first form of the file has no magic.
  So the tool takes bytes for such a file only when the header has
  zeros where it must, a name of 1 to 63 bytes, and sizes that give the
  size of the file. MacBinary II adds a check of the header, and
  MacBinary III adds the magic `mBIN`: the tool knows the three forms.

For a script that was kept in a resource fork, and then put in an
archive, give the AppleDouble file to the tool:

```sh
osatool decompile __MACOSX/._forked.scpt
```

A script of the classic Mac OS is often kept as a MacBinary file. The
Script Editor of System 7 wrote a script in the resource `scpt` 128 of
its file, and the data fork is empty:

```
 $ osatool decompile hello.scpt.bin
 note: the file is a MacBinary file: the only compiled script that the file holds is read: scpt:128
 display dialog "Hello, World!"
```

`osadecompile` reads no MacBinary file.

#### A script inside other data

A file that is not a script can hold one as it is: a program, a property
list in the binary form, an archive that does not compress, a memory
image. The tool searches the data of a file only when nothing else gave
a script.

A script starts with its magic, and it ends with a trailer that names
its component. Between the two, nothing says how long the script is. So
the tool tries each trailer after a magic, the nearest first. The data
from the magic to that trailer must be read as a script with no error:

```
… FasdUAS 1.101.10 … FasdUAS 1.101.10 … ascr 0001 000d fadedead … ascr 0001 000d fadedead …
  └ a script that carries another one as data: the first trailer ends the inner script,
    and the outer script is cut there; the second trailer gives the whole script
```

* A script inside a script that was found is not given again:
  `decompile` opens it from the script that carries it
  ([5.6](#56-a-script-inside-a-script)).
* The size of a script is even, as a compiler writes it.
* The work stays in proportion to the size of the data. A file can be
  made of magics and trailers alone, and each pair of them would be one
  more reading. So the search gives 64 scripts at most, it reads data as
  a script 1,024 times at most, and all these readings take eight times
  the size of the data at most. It keeps the place of 1,048,576 trailers
  and it looks at 4,194,304 pairs of a magic and a trailer. A note says
  when one of these limits stopped it.
* A file that starts as a compiled AppleScript is that script. What
  follows its root object is not searched.
* The trailer of a JXA script makes any text a script for the system
  ([1.2](#12-start-and-end)). A program that has such a script as its
  last bytes is not text: the tool searches it like other data.

The search does not find a script that is stored in another form: as
base64 text in an XML property list, or in an archive that compresses.

#### A folder

The tool looks at every file under a folder. It reads the first 4,096
bytes and the last 12 bytes of a file, which are enough to know a
script. It reads a file in full when the file is a resource file, an
AppleDouble file or a MacBinary file, and it reads the resource fork of
each file that has one.

* A link is not followed: a script is found once, at its own place.
  The folder that is given can be a link.
* A file of a folder is not searched for a script inside its data.
* The walk has no limit on the number of files. A folder cannot ask for
  more work than it has files: the tool looks once at each file, and it
  follows no link. So the time is in proportion to the folder: 0.1
  seconds for an application of 3,800 files, and 5 seconds for one of
  126,000 files.
* A note says how many files could not be opened.

One thread walks the folder, and other threads look at the files:

```
 the walk                      a short queue        the readers
 the entries of a folder  ──▶  64 files at most ──▶ 6 threads, or 16 for a slow disk:
 at once, with their sizes                          open, read the start, read the end
        ▲                                                    │
        └─────────── the scripts that were found ◀───────────┘
```

* **The walk is cheap:** The system gives all the entries of a folder
  at once, each with its kind and its sizes (`getattrlistbulk`), so no
  call is made for one file. The 1.1 million files of an
  `/Applications` folder are walked in 13 seconds.
* **A look at a file is not:** It is three questions to the disk: open
  the file, read its start, read its end. A hard disk moves its heads
  for each one. On a set of four hard disks, a look took 18
  milliseconds, and a search with one thread waited for the disk nine
  tenths of its time. A disk answers several questions at the same
  time, so several threads ask.
* **The tool times the looks to know the disk:** There are 6 readers.
  While a look takes more than 2 milliseconds on average, there are 16.
  A solid-state disk answers in a fraction of a millisecond. More
  readers then wait for each other inside the system: the search is no
  faster, it takes twice the processor time, and it is slower when the
  files are in memory.

| The folder                                               | 1 reader | 6 readers | 16 readers |
|----------------------------------------------------------|----------|-----------|------------|
| 20,000 files on hard disks, read for the first time      | 353 s    | 84 s      | 39 s       |
| `/Applications`: 1.1 million files on a solid-state disk | 200 s    | 52 s      | 47 s       |
| an application of 126,000 files, already in memory       | 13 s     | 5 s       | 8 s        |

The main script of a bundle is looked at before the walk, so it is
always the first script that is found. With `--sort`, the walk takes
the entries of each folder in the order of their names, and a script
waits only for the files before it that no reader has ended.

### 1.9 The format for other tools

The folder `Templates` holds the format of this section in two forms,
for tools that are not `osatool`:

* **`AppleScript Compiled.tcl`:** A template for Hex Fiend. A template
  is a program. This one reads a file as the loader of the system
  does, with a table of references, and it shows each object inside
  the object that holds it. `osatool tree` has the same template in
  Swift, and prints the same tree ([10.9](#109-how-tree-works)).
* **`applescript_compiled.ksy`:** A description for Kaitai Struct. The
  compiler of Kaitai Struct makes a parser from a description, in
  Python, in JavaScript and in other languages. The Kaitai Web IDE
  shows a file with a description. A description is not a program: it
  has no variable, so it cannot keep a table of references.

A reader with no table can still read the objects, because the objects
of a file follow each other. The bytes of an object are its header and
its body. The objects that a list, a record or a block holds are not
in its body: they come after it, each one at the place where the
loader first needs it. The header gives the length of the body
([1.3](#13-objects)), with the first bytes of the body for a long
block. So a reader can go from one object to the next. For a file that
a compiler wrote, this reader finds the objects that the loader reads,
in the same order.

Such a reader does not know which object holds which. It also cannot
know where the root object ends. So the description gives less than
the template, and it differs from the loader on a file that was
changed by hand:

| In the file                                                        | The template for Hex Fiend                                   | The description for Kaitai Struct                                     |
|--------------------------------------------------------------------|--------------------------------------------------------------|-----------------------------------------------------------------------|
| the objects                                                        | a tree, as the loader reads them                             | a flat list, in the order of the file                                 |
| a reference to an object that was read                             | shown with what the object is                                | a number                                                              |
| a slot of a block                                                  | shown with its name, for the classes that the template knows | a place in a list                                                     |
| a text in UTF-16                                                   | characters                                                   | characters, when the byte string follows the text block that names it |
| a styled text                                                      | characters                                                   | bytes: MacRoman has no name that every language of the compiler knows |
| a character that hides text ([5.7](#57-characters-that-hide-text)) | a placeholder                                                | the character itself                                                  |
| a name whose value is not its key ([5.3](#53-names))               | a note                                                       | the two names, with no check                                          |
| a reference that does not match                                    | nil for the object, as the loader, and an error at the sixth | not checked                                                           |
| bytes after the root object                                        | shown as bytes that are not an object                        | read as objects while they start as an object                         |
| an end or a version that the system does not accept                | a note                                                       | a value: `is_compiled_script`, `is_version_accepted`                  |
| a size that the loader refuses                                     | an `Error` entry                                             | an error of the parser                                                |

The list of objects of the description ends where fewer than five
bytes are left before the trailer, or with a byte that is not a kind.
The bytes that are left are one field, `padding`.

Nothing in a byte string says what its bytes are. A text of the script
is a value block of class 177, whose slot 1 names a byte string, and a
compiler writes that byte string immediately after the block. So the
description gives a byte string as characters when the object before
it is such a block, with the reference of the byte string in slot 1.
It does not find the text of a block that names an object further in
the file.

The compiler of Kaitai Struct, version 0.11, makes a parser from the
description in each of its languages except Nim: the Nim part of the
compiler does not have the `valid` check with an expression, which the
description uses. The tests run the parser in Python only
([10.6](#106-tests)).

## 2. Script structure

### 2.1 Tables

The root object is a value block of class 15: the wrapper of the script.
The last slot of the wrapper holds the table of the script. A script
object has a wrapper and a table of the same form.

```
 wrapper (class 15)
 ├─ [1]  the name of the script object (nothing for the root)
 ├─ [2]  the stored source: nothing in a run-only script
 ├─ [3]  the parent: the value of `property parent`, or the default
 └─ [4]  the table
         ├─ [0]  the table of the enclosing script, or nothing
         ├─ [1]  the names: the name of entry 2, of entry 3, …
         ├─ [2]  an entry: the value of a property, a function, a script object
         ├─ [3]  an entry
         └─ …
```

The name of entry `n` is at position `n - 2` in the names. The entries
of a table are the properties, the handlers and the script objects that
the source has at that level, and a few values of the runtime.

Slot 0 of the table of a script object links it to the table of the
enclosing script. The compiler writes this link only when a function
inside the enclosing script finds a name of that script, or of a script
further out: a property, a script object, or a name that a `global`
line declares there. Every script object of the enclosing script then
has the link. In every other case, and for the root, slot 0 holds
nothing.
[4.6](#46-function-class-and-the-global-line) says what the link shows
about the source.

The statements at the top level of a script are a function like the
others: the run handler. The compiler puts these statements after
everything else, so this function is the last entry of the table. A run
handler that the source writes as `on run … end run` is an entry at the
place where the source has it. So the run handler is not always the
last entry.

Without `property parent`, slot 3 holds the default parent:

* For the root, it is a marker: a value block of class 15 with size 0,
  so with no slot.
* For a script object, at any depth, it is the wrapper of the root. The
  file stores the reference 0 there. It is not the wrapper of the
  enclosing script.

Two entries can hold one handler, or one script object. The compiler
writes this for a property whose value is a handler:

```
 on helper() … end helper     entry "helper" ──▶ the function "helper"
 property h : helper          entry "h" ──────▶ the same function
```

The function keeps its own name in its slot 1, so the entry `h` holds a
function with another name. The tool prints the handler once, at the
entry that has its name, and it prints `h` as a property.

The two entries can be in two tables. The value of a property can be a
handler, or a script object, that another script object defines:

```applescript
script O
    script P
        on f()
            return 1
        end f
    end script

    script Q
        property a : f of P
    end script
end script

property h : f of P of O
property s : P of O
```

The entries `a` and `h` hold the function `f`, and the entry `s` holds
the wrapper of `P`. The file does not keep the words `of P of O`, and
the name alone is not enough: `property h : f` does not compile,
because the script has no `f`. So the tool finds the table that defines
the stored object. Then it names the script objects from that table out
to the first table that encloses both the object and the property:

| The table of the property | The table that defines the handler | The tool prints |
|---------------------------|------------------------------------|-----------------|
| the script                | `P`, in `O`                        | `f of P of O`   |
| `Q`, in `O`               | `P`, in `O`                        | `f of P`        |
| `P`                       | `P`                                | `f`             |
| `Q`, in `O`               | `O`, or the script                 | `f`             |

The last two rows need the name only: the compiler searches a name in
the script object of the property, then in each enclosing script. The
tool finds the stored object itself, not its name. So, when two
handlers have the same name, it knows which one the property holds. The
same rule gives `property parent : P of O`, and a handler or a script
object that is an item of a list or of a record: `{f of O, O}`.

The compiler computes the value of a property when it compiles the
script. The entry holds the result, and the file does not keep the
expression:

| In the source          | In the file, and what the tool prints |
|------------------------|---------------------------------------|
| `property a : 2`       | `property a : 2`                      |
| `property b : a * 2`   | `property b : 4`                      |
| `property c : {a, b}`  | `property c : {2, 4}`                 |
| `property d : "x" & a` | `property d : "x2"`                   |
| `property e : a > 1`   | `property e : true`                   |

A list, a record or a text that a property takes from another property
is not a copy. With `property m : {1, 2}` and then `property l : m`,
or `property l : m of O`, the two entries hold one stored list
([1.4](#14-references)). A list, a record or a text that the source
writes in two properties is stored two times. So one stored object in
two entries comes from a name, and the tool prints that name at the
second entry: `property l : m`. It does the same for an item of a list
or of a record: `property c : {m, 3}`. With the value in both places,
the source compiles to another file, which stores two lists.

A date, an alias, a file and `«data …»` are stored objects too: each is
one block of raw data ([1.5](#15-lists-records-and-blocks)), and a
property that takes it by a name holds the same block. The other
values leave nothing that shows the name:

| The value of `e`                          | The entry of `property f : e`    | The tool prints  |
|-------------------------------------------|----------------------------------|------------------|
| a list, a record, a text                  | the same stored object           | `property f : e` |
| a date, an alias, a file, `«data …»`      | the same block of raw data       | `property f : e` |
| an integer, a real, a boolean, a constant | the value again                  | the value        |
| an application                            | another object, the same content | the value        |

For the last two rows, the name and the value compile to the same
file. Two blocks of raw data with the same bytes are not one object:
`property f : date "…"`, with the date of `e` written again, is stored
as another block, and the tool prints the date again.

The compiler finds a name in two ways, and the file shows which one
the source had. A name alone is searched in the tables around the
property, and every script object on that way gets the link to the
table around it ([4.6](#46-function-class-and-the-global-line)). A
property of the script can also be taken as a property of the script
object, because the script is its parent. That search leaves no link:

```applescript
property base : {3, 4}

script Square
    property sides : base          -- `Square` has the link to the script
end script

script Circle
    property sides : base of me    -- with this line alone, no link
end script
```

`my base` and `its base` compile to the same file as `base of me`. So
the tool prints `base of me` when a script object on the way has no
link, and the name alone in every other case. In the example, the two
script objects have the link, because `Square` needs it: the tool
prints `base` in both.

A property named with a word of the language is read in another way.
The compiler reads the word alone as a property of `it`, and this
search leaves no link. So the tool prints the word alone, or with `its`
when the word alone is something else
([6.2](#62-a-word-that-names-a-property)): after `property class : {4}`,
it prints `property c : its class`. After `of`, the word is the
property: `name of O`.

A list, a record, a text or a block of raw data inside the value of a
property is one stored object too. A property takes it with the item
or with the label that leads to it, and the two entries then hold that
one object:

```applescript
property a : {{1}, {x:"s"}}
property b : item 1 of a
property c : x of item 2 of a
property d : {b, c}
```

So the tool also knows what is inside the value of each property, with
the steps that lead to it, and it prints these steps before the name.
When two names give the same object, it prints the one with fewer
steps: `{b, c}` in the last line, not `{item 1 of a, x of item 2 of a}`.
A number is not a stored object: `property n : item 2 of a`, with
`{{1}, 3}`, is printed `property n : 3`.

A reference stays a reference: `property r : a reference to q` holds a
stored reference ([1.5](#15-lists-records-and-blocks)). A script object
that is defined in a handler is different: code gives a value to each
of its properties when the handler runs
([2.5](#25-two-kinds-of-script-objects)).

The parent is a property too, so it is not always a small value. With
`property parent : load script …`, the compiler runs the command when
it compiles the script, and it stores the whole library in slot 3: its
properties, its handlers and their code. No entry of the table holds
them. So a tool that reads only the entries does not show that code.
`osatool` prints the library as a script object named `scriptObject`.

The line `property parent : x` also makes an entry of the table. The
name of this entry is the code `pare`, and the entry holds nothing: the
value is in slot 3 of the wrapper. The codes `pare` and `pimr` are
never names of properties.

All the `use` lines are stored in one entry, whose name is the code
`pimr`. This entry holds a list (class 4). Each item of the list is a
record, and the items are in the order of the lines:

| `use` line                                         | Key    | Value                                                                    |
|----------------------------------------------------|--------|--------------------------------------------------------------------------|
| `use AppleScript`                                  |        | no item                                                                  |
| `use AppleScript version "2.4"`                    | `vers` | the text of the version                                                  |
| `use scripting additions`                          | `cobj` | class 20 around class 22: the script, `osax`                             |
| `use framework "Foundation"`                       | `cobj` | class 20 around class 24: the script, `frmk`, the name                   |
| `use script "Tools"`, `use tools : script "Tools"` | `cobj` | class 20 around class 24: the script, `scpt`, the name                   |
| `use application "Finder"`                         | `cobj` | a descriptor: the alias of the application                               |
| `use application id "com.apple.finder"`            | `cobj` | class 20 around class 25: the script, `capp`, the identifier, `kfrmID  ` |

In these values, "the script" is slot 1: the wrapper of the script
itself. The other values are the next slots, in this order.

* **A version:** A line for a script library or for an application can
  ask for a version: `use script "Tools" version "1.2"`. The record of
  the line then has a second binding, with the key `vers` and the text
  of the version.
* **`use AppleScript` alone:** This line adds no item. When it is the
  only `use` line, the entry is there with an empty list, and the tool
  prints the line. Beside another `use` line it leaves nothing: the
  file is the same without it.

A `use` line that gives a name to what it uses is also an entry of the
table, under that name. For `use tools : script "Tools"`, the value of
this entry is a second block of class 20, of the same form, and the
two blocks hold the same text block for the name of the library. So
the tool prints each line at its place in the list, and it takes the
name from the entry.

`property parent : tools`, after such a line, puts the block of the
entry in slot 3, and the tool prints the name. `property parent :
script "Tools"` does not: the compiler loads the library when it
compiles the script, and it stores a copy of the library in slot 3, as
it does for `load script`. The tool prints this copy as a script
object ([7.3](#73-what-is-known-to-differ-from-apples-tools)).

### 2.2 A function

A handler is stored as a function: a value block of class 16 or 17, with
eight slots.

| Slot | Holds                                                             |
|------|-------------------------------------------------------------------|
| 1    | the name: an identifier, or an event for a handler of a command   |
| 2    | the stored source of its statements: nothing in a run-only script |
| 3    | the direct parameter, or the positional parameters: one pattern   |
| 4    | the labeled parameters: a record of patterns                      |
| 5    | the variables: one name for each, in the order of their numbers   |
| 6    | the literals: every value that the code uses by its number        |
| 7    | the code: a byte string                                           |

**The name:** Slot 1 says which kind of handler the function is:

| Slot 1                  | The function is                                              |
|-------------------------|--------------------------------------------------------------|
| a user identifier       | a handler with a name of the script: `on f()`                |
| the event `aevt`/`oapp` | the run handler                                              |
| the event of a command  | a handler of that command: `on open x` has `aevt`/`odoc`     |
| the event `ascr`/`init` | an init function: see [2.5](#25-two-kinds-of-script-objects) |

A listing shows an event with its six codes:
`event("aevt","oapp","null",…)`. The tool prints a handler of a command
with the word of that command: `on open x`. When no dictionary has the
event, the tool prints the raw form: `on «event zzzzyyyy» x`.

A handler that the source writes with colons has a name with one `_`
for each parameter. The handler `on tableView:tv row:r` has the name
`tableView_row_`
([7.3](#73-what-is-known-to-differ-from-apples-tools)).

The class says one thing about the source: whether a function nested in
this function uses its names. See
[4.6](#46-function-class-and-the-global-line).

A **literal** can be any value: a text, a number, a code, the name of a
global, an application, and also another function. A script object that
is defined inside a handler is stored in this last way: see
[2.5](#25-two-kinds-of-script-objects).

### 2.3 Parameters

The parameters are stored as a pattern. The system reads this pattern
when the handler is called (`TUASEnvironment::BindHeapArguments`):

| Stored as                     | Meaning                                    | Source                               |
|-------------------------------|--------------------------------------------|--------------------------------------|
| an identifier                 | a name                                     | `x`                                  |
| a block of class 4, or a list | a list of patterns                         | `{a, b}`                             |
| a record                      | a record of patterns                       | `{x:a, y:b}`                         |
| a block of class 123          | a pattern, its type, its default value     | `x as integer`, `given name:n : "?"` |
| any other value               | a value that the argument must be equal to | `1`                                  |

**Which slot holds what:** Slot 3 of the function holds one pattern.
Slot 4 holds a record with one binding for each labeled parameter: the
key is the label, and the value is the pattern of that parameter. A
slot with no parameter holds nil or the empty list.

| Header                          | Slot 3            | Slot 4                      |
|---------------------------------|-------------------|-----------------------------|
| `on f()`                        | nothing           | nothing                     |
| `on f(a, b)`                    | the list `{a, b}` | nothing                     |
| `on f of x above y given k:v`   | `x`               | `'abve'` → `y`, `"k"` → `v` |
| `on f to x`                     | nothing           | `'to  '` → `x`              |
| `on f of {a, b} by y`           | the list `{a, b}` | `'by  '` → `y`              |
| `on run argv`                   | `argv`            | nothing                     |
| `on run {a, b}`                 | the list `{a, b}` | nothing                     |
| `on display dialog m buttons b` | `m`               | `'btns'` → `b`              |

* **One list, two headers:** `on f(a, b)` and `on run {a, b}` store the
  same pattern. The name in slot 1 says which header the source has. A
  list in slot 3 is the list of the positional parameters only for a
  handler with a name of the script and no labeled parameter. In every
  other case, slot 3 is one direct parameter.
* **Labels:** A label is a code for a preposition (`'to  '`, `'abve'`,
  `'by  '`) and for a parameter of a command (`'btns'`). A label after
  `given` is a user identifier.
* **A type or a default value:** In a block of class 123, slot 1 is the
  pattern, slot 2 is the type and slot 3 is the default value. A slot
  holds nothing when the source does not have that part. A type can be
  a list: `x as {text, list}`.

**Only a name gets a variable:** The names of the pattern get the first
variables of the function, in the order in which they appear. In
`on f(1, x)`, `x` is variable 0.

A name can be a **code identifier** ([1.6](#16-identifiers)): a word of
the language, or of a scripting addition, that names a property.

```
 on join(parts, quote)          slot 3:  "parts", 'quot'
                                slot 5:  "parts", 'quot'
```

The compiler keeps a variable for such a word, and it stores the code as
the name of the variable in slot 5. A word that names a class or an
enumerator gets no variable: it is a value that the argument must be
equal to. The pattern stores the two in the same way, as a code. So a
code in a pattern is a name when the next variable of slot 5 has the
same code, and a value when it does not:

```
 on f(«class quot», x, quote)   slot 3:  'quot', "x", 'quot'
                                slot 5:  "x", 'quot'
```

| In the source                                         | In the pattern | Variable |
|-------------------------------------------------------|----------------|----------|
| `quote`, `name`, `path`: a word that names a property | the code       | yes      |
| `«property zzzz»`                                     | the code       | yes      |
| `text`, `yes`: a class, an enumerator                 | the code       | no       |
| `«class quot»`, `«constant ****quot»`                 | the code       | no       |

The compiler refuses a few words as a parameter: `it`, `me`, the name of
a command (`count`, `log`, `beep`), `styled text` and
`international text`.

### 2.4 Names: four ways to reach a value

| In the source                                                                                             | Instruction                       | How the value is found                                        |
|-----------------------------------------------------------------------------------------------------------|-----------------------------------|---------------------------------------------------------------|
| a variable of the handler                                                                                 | `PushVariable n`                  | by its number                                                 |
| a global                                                                                                  | `PushGlobal n`                    | by its name, which is literal `n`                             |
| a name of an enclosing scope: a property, a handler, a script object, a variable of an enclosing function | `PushParentVariable depth, index` | by its position in that scope: `depth` 1 is the nearest scope |
| a property of an object                                                                                   | `MakeObjectAlias`                 | by a specifier made on the stack                              |

The runtime uses the number of a variable, not its name
(`BCPushVariable`). The name is only stored **beside** the variable, in
slot 5.

For a plain name, the compiler chooses the instruction from the place
where the name is used:

```
 in a handler                        in the run handler of the script
 x          a variable               x          a global
 global x   a global                 local x    a variable
```

Three more rules decide what a plain name is:

* **A name of an enclosing scope:** In a handler, a plain name that is
  also a property of the script, or a variable of an enclosing handler,
  is that outer name. With a `local x` line, it is a variable of the
  handler. The tool prints a `local` line for such a variable.
* **The place of a variable:** The function keeps its variables in a
  table ([2.2](#22-a-function)): the parameters, then each other name
  at the place that the compiler gave it. Without a `local` line, a
  name gets the next place at its first use, in the order of the code.
  A `local` line gives places to its names where it stands, in its
  order. `set b to a & c` gives `a`, `c`, `b`, and `error a number b`
  gives `b`, `a`. The names of an `on error` line get their places
  where the line is.
* **Names that need no line:** A parameter, the variable of
  `repeat with` and the variables of `on error` are variables in every
  handler, also in the run handler of the script. So is the name of a
  script object that a statement defines (`script s`). The compiler
  refuses a `local s` line before `script s`.
* **A `global` line among declarations:** Among the declarations of a
  script object, a `global` line applies only to what follows it.

A script object has a run handler too: the statements that the source
has in the script object. There, a plain name is a variable, not a
global. So the line `global x` of another handler names another
variable.

A word of a dictionary that names a property is a name too. Where the
handler has a variable with that code, the word is that variable
(`PushVariable`). Where it has none, the compiler chooses by the word:

| In the source                                | Compiled as                                              |
|----------------------------------------------|----------------------------------------------------------|
| `quote`, `pi`, `tab`, `result` (12 words)    | `PushGlobal`: the literal is the code                    |
| `name`, `path`, `size` (101 words)           | `name of it`: `PushIt`, `PushLiteral`, `MakeObjectAlias` |
| `text`, `integer`: a word that names a class | `PushLiteral`: the class                                 |
| `«class quot»`: a class given by its code    | `PushLiteral`: the class                                 |
| `styled text`, `international text`          | `every styled text`                                      |

The 12 words are `AppleScript`, `days`, `hours`, `linefeed`, `minutes`,
`pi`, `quote`, `result`, `return`, `space`, `tab` and `weeks`.

So a word that names a property is never the class with the same code.
After `as`, and as the class of items, the compiler refuses it:
`x as name`, `every name of x`. There the class is written with its
code: `x as «class pnam»`.

`set quote to 1`, in a handler with no such variable, sets the global:
it creates no variable. The compiler refuses `local quote`, and it
refuses `script quote`.

### 2.5 Two kinds of script objects

A script object that is written at the top level of a script, or of
another script object, is an entry of the table. No code creates it when
the script runs: it is already in the file.

A script object that is written **inside a handler** is created each
time the handler runs. The file holds no table for it. The file holds a
function that creates the object. This document calls it the **init
function** of the script object, because its name is the event
`ascr`/`init`.

```applescript
on t(v)
    script s
        property c : 1
        on show()
            return c
        end show
    end script
    return s
end t
```

```
 the function "t"
   PushLiteral "s"                  the name of the object
   PushLiteral statement            its place in the source
   DefineActor literal 2            literal 2 is the init function of the object
   EndDefineActor
   PopVariable "s", StoreResult
   PushVariable "s", Return         return s

 literal 2 of "t": the init function, named by the event ascr/init
   Push1, PopVariable "c"           property c : 1
   StoreResult
   DefineProcedure literal 1        literal 1 is the handler `show`
   Return

 literal 1 of that function: the function "show"
   PushParentVariable 1, 0          `c`: entry 0 of the enclosing scope
   Return
```

The properties of such an object are the variables of its init function.
So the code of the object is three levels deep, and each level is a
literal of the level before it:

```
 function "t" ──literal──▶ function ascr/init ──literal──▶ function "show"
```

`DefineActor` takes the name of the object and, above it, the stored
source of the object (`BCDefineActor`). `PushUndefined` is in the place
of a value that the source does not have:

```
 script … end script, with no name
   PushUndefined                     no name
   PushLiteral statement
   DefineActor, EndDefineActor
   StoreResult                       no variable is set: the object is the `result`

 script a … end script, with nothing in it
   PushLiteral "a"
   PushUndefined                     no stored source
   DefineActor, EndDefineActor
   PopVariable "a", StoreResult
```

Slot 5 of the init function has a name for each property, and then for
each handler of the object. The line `property parent : x` has a name
there too: the code `pare`. No `PopVariable` sets this variable: the
parent is set with `DefineProperty` ([3.4](#34-instruction-set)).

A tool that lists only the functions of the tables does not show this
code. `osatool disassemble` lists it: the `path` of such a function ends
with `.literal[n]`. The tool lists such nested functions down to 64
levels. Past that depth, a diagnostic says that some functions are not
listed.

Among the declarations of a script, `script s … end script` is always
an entry of the table. So when the code of a run handler has a
`DefineActor` outside every block, the source had an explicit
`on run … end run` handler.

Inside a block of the statements of a script (`tell`, `if`, `repeat`,
`try`), `script s … end script` is a statement, as it is in a handler.
The run handler then creates the object with `DefineActor`, and the
source needs no `on run` line:

```applescript
tell application "Finder"
    script s
        on f()
            return 1
        end f
    end script
end tell
return s
```

A script object that a statement defines can have no name:
`script … end script`. The compiler then writes `PushUndefined` in the
place of the instruction that pushes the name.

### 2.6 The stored source

An editable script keeps its source, so that Script Editor and
`osadecompile` can print it. It is not kept as text. It is a tree of
records: one for each line, statement and expression. The script, each
script object and each handler have their part of the tree in slot 2.

A run-only script has nothing in these slots. But it keeps the tree of
a script object that is defined inside a handler: this tree is the
literal that the handler pushes before `DefineActor`
([2.5](#25-two-kinds-of-script-objects)). So such a script still has the
comments of that script object, and of its handlers. These are the
comments from the `script` line to the last line before `end script`.
The script does not have a comment on the `end script` line. It does
not have the comments of the handler that defines the object.

A record has a tag, a type, two offsets, and slots. The first three
slots hold nothing. The tool reads these tags:

|      Tag | What it is                   | Slots                                                          |
|---------:|------------------------------|----------------------------------------------------------------|
|      104 | a script object              | 3: its name, 4: its content                                    |
|      105 | a handler                    | 3: its first line, whose slot 3 is its name, 4: its statements |
|      106 | a property                   | 3: its name, 4: its value                                      |
|      107 | a block                      | 3: a list of items                                             |
|      108 | a line                       | 3: what the line holds, 4 and 5: the text of its comment       |
|      119 | `using terms from`           | 3: its statements, 4: its application                          |
|      120 | a `use` line                 | 3: the name that it gives to what it uses, or nothing          |
|       90 | `if`                         | type 1 when the statement is on one line: `if x then y`        |
|       79 | `tell`                       | type 1 when the statement is on one line: `tell x to y`        |
|      101 | `get`                        | around the expression of the statement `get x`                 |
| 114, 115 | `set`, `copy`                | 3: the value, 4: the target                                    |
|       52 | an object given by its place | 3: its class, 4: its place                                     |
|       50 | every object of a class      | 3: its class                                                   |
|      110 | a part with its container    | 3: the part, 4: the container                                  |
| 102, 103 | `me`, `it`                   | none                                                           |
| 61 to 69 | a comparison                 | 3 and 4: its two sides                                         |
|       72 | `not`                        | 3: the test                                                    |

The type of a handler record (105) is 256 when the source starts the
handler with `to`, not `on`.

What a handler or a block statement holds for its statements is a
block, or one item with no block around it, or nothing.

A **line record** adds something to what it holds. Its type says what:

|    Type | What the line adds                                                       |
|--------:|--------------------------------------------------------------------------|
|       0 | `(* … *)` at its end                                                     |
|       1 | `-- …` at its end                                                        |
|       6 | `# …` at its end                                                         |
|       2 | nothing: a line of the script, or an empty line                          |
| 3, 4, 7 | `-- …`, `(* … *)`, `# …` after the first line of the block that it holds |
|       5 | parentheses around an expression                                         |
|       9 | a line that goes on (`¬`) before an item                                 |
|      10 | a line that goes on (`¬`) after a value                                  |
|     256 | the word `the` before a value                                            |

```applescript
on f(a) -- F                  type 3: holds the block of the statements of `f`
    -- A                      type 1: holds nothing
    set x to 1 (* B *)        type 0: holds the `set` statement
    if a then # C             type 7: holds the block of the `then` part
        log x
    end if -- D               type 1: holds the `if` statement
end f
```

A comment is a line of its own, or the end of a line: the compiler does
not allow one in the middle of a line. The text of a comment is stored
without its marks, twice: as bytes in slot 4, and in UTF-16 in slot 5.
An empty comment has neither.

`set the y to the x` has two line records of type 256, each one around
a value, with no text. A comment with no text, `(**)`, has the type 0.
A comment after such a value is a record of its own, around the record
of the word. So a record of type 256 with no text is no comment: it is
the word `the` before what the record holds.

An **empty line** of the source is a line record of type 2 that holds
nothing.

The two offsets of a record are those of its code in the function: where
it starts, and where it ends. A comment on a line of its own, or an
empty line, has the offset of the code that follows it:

```
 0006  PushVariable y          -- A, on a line of its own: 6 to 6
 0007  Push2                   if y > 2 then: 6 to 23
 0008  GreaterThan
 0009  TestIf
 000c  PushVariable y              log y: 12 to 17
 …
 0012  GetResult                   -- B, the last line of the block: 18 to 18
```

Among the declarations of a script, or of a script object, a comment or
an empty line has no offset: both are 0. Only its place in the list says
where it is.

The second offset of a **`using terms from` block** in a handler says
where the block ends. The code most often has nothing for it
([4.1](#41-blocks)). It is the offset of the last instruction of the
block, or the one after:

```
 0000  PushIt, PushLiteral 'osax', MakeObjectAlias, Pop    using terms from scripting additions
 0004  Push1, Push0, MessageSend log                           log 1
 0009  StoreResult                                         end using terms from: 0 to 9
 000a  …                                                   the statement after the block
```

The record of **an object given by its place** (52) has a type that
says how the source wrote the place:

| Type | The source has                                            |
|-----:|-----------------------------------------------------------|
|    0 | the number after the class: `item 1 of x`                 |
|    1 | a word before the class: `first item of x`                |
|  256 | `front` before the class: `front item of x`               |
|  257 | `back` before the class: `back item of x`                 |
|  258 | a number with an ending before the class: `1st item of x` |

The words are `first` to `tenth`, for the places 1 to 10, and `last`,
for the place -1. `front` is the place 1, and `back` is the place -1.
The compiler takes any ending after a number: `1st`, `1th`, `1nd`. The
record keeps only the number, and Apple's tools write the ending again:

* `th` after a number that is 0 or less: `0th`, `-1th`;
* `th` after a number whose last two digits are 11, 12 or 13: `11th`,
  `112th`;
* after any other number, `st`, `nd`, `rd` or `th`, as its last digit
  is 1, 2, 3 or another one: `21st`, `22nd`, `103rd`, `4th`.

The second offset of this record is the offset after the instruction
that makes the object. One instruction makes one object:

```
 0000  PushGlobal x                set y to first item of x
 0001  PushLiteral 'cobj'          first item of x: 1 to 4
 0002  Push1
 0003  MakeObjectAlias index
 0004  GetData
 0005  PopGlobal y
```

The other records that say how an expression was written have the
same second offset: the offset after the instruction that makes the
value of the expression.

The record of **every object of a class** (50) has the type 0 for
`every item of x`, and the type 1 for the plural name, `items of x`.
`text of x` has no such record: its record is the one of a part with
its container, and the part is the class.

The record of **a part with its container** (110) has a type that says
how the source named the container:

| Type | The source has | The record holds                |
|-----:|----------------|---------------------------------|
|    0 | `name of x`    | the part, then the container    |
|  256 | `name in x`    | the same                        |
|    3 | `x's name`     | the same                        |
|    1 | `my name`      | the part, then a record of `me` |
|    2 | `its name`     | the part, then a record of `it` |

The record of `me` (102) and the record of `it` (103) have the offsets
of their own instruction, `PushMe` or `PushIt`. `my q's name` is a
record of type 1 around a record of type 3. But the code is the name
of `q of me`. So the word `my` does not belong to one part of the code:
it belongs to `me`.

```
 0000  PushMe                      my q's name: type 1, 0 to 5
 0001  PushLiteral "q"             me: 0 to 1
 0002  MakeObjectAlias property    q: 1 to 3
 0003  PushLiteral 'pnam'          q's name: type 3, 1 to 5
 0004  MakeObjectAlias property
 0005  GetData
```

The record of **a comparison** has the tag of its operator, and a type
that says which words the source has:

| Tag | Type 0        | Type 1                        | Type 3 | Type 256                          | Type 257               |
|----:|---------------|-------------------------------|--------|-----------------------------------|------------------------|
|  61 | `=`           | `is equal to`                 | `is`   |                                   |                        |
|  62 | `≠`           | `is not equal to`             |        | `is not`                          |                        |
|  63 | `>`           | `is greater than`             |        | `is not less than or equal to`    | `comes after`          |
|  64 | `≥`           | `is greater than or equal to` |        | `is not less than`                | `does not come before` |
|  65 | `<`           | `is less than`                |        | `is not greater than or equal to` | `comes before`         |
|  66 | `≤`           | `is less than or equal to`    |        | `is not greater than`             | `does not come after`  |
|  67 | `starts with` |                               |        | `begins with`                     |                        |
|  68 | `ends with`   |                               |        |                                   |                        |
|  69 | `contains`    | `is in`                       |        |                                   |                        |

The compiler takes more words than these, and it stores each one as
one of these types: `equals` and `equal to` are the type 1 of `=`,
`isn't` is `is not`, `/=` is `≠`, `<=` is `≤`, `is contained by` is
`is in`. For `a is in b`, the code is the one of `b contains a`: the
record has its two sides in the order of the code.

`a does not contain b` is a record of `not` (72) directly around the
record of `contains`. So are `a does not start with b` and
`a does not end with b`, and `a is not in b` with the type 1 of
`contains`. When the source has `not (a contains b)`, a line record of
type 5, for the parentheses, is between the two.

The record of **the word `the`** (a line record of type 256) has the
offsets of the value that it holds:

```
 0008  PushVariable x              set y to the name of the x
 0009  PushLiteral 'pnam'          the x: 8 to 9
 000a  MakeObjectAlias property    the name of the x: 8 to 11
 000b  GetData
 000c  PopVariable y
```

The target of `set` and of `copy` is not a value: its record has no
offsets, and neither has a record of a container in it. The parts
inside have theirs. A target that is a variable has no code of its
own, and no offset at all: its word `the` is found only in slot 4 of
the record of the statement.

```
 000e  PushVariable y              set the name of the x to y
 000f  PushVariable x              the name of the x: line (256), 0 to 0
 0010  PushLiteral 'pnam'            a part with its container, 0 to 0
 0011  MakeObjectAlias property        the property: 16 to 18
 0012  SetData                         the x: line (256), 15 to 16
```

In a **`return` statement**, the record of the whole value ends one
instruction later: after the `GetData` that reads the value. The
records inside it end where their code ends. No other statement does
that.

```
 0027  PushVariable x              return the name of x
 0028  PushLiteral 'pnam'          the property: 40 to 42 (0x28 to 0x2a)
 0029  MakeObjectAlias property    the name of x: 39 to 43 (0x27 to 0x2b)
 002a  GetData
 002b  Return
```

## 3. Bytecode

### 3.1 Instruction format

```
 ┌────────┬──────────────┬──────────────┐
 │  byte  │   operand    │   operand    │     zero, one or two operands:
 │        │   2 bytes    │   2 bytes    │     each operand is a signed
 └────────┴──────────────┴──────────────┘     16-bit number
```

Five instructions hold their operand in the byte itself, in its low four
bits: `PushVariable`, `PopVariable`, `PushGlobal`, `PopGlobal` and
`PushLiteral`. For a number that does not fit in four bits, the
`…Extended` form of the instruction has a 16-bit operand after the byte.

**The operand of a branch is a distance**, counted from the address of
the operand:

```
 00000  59 00 04    Jump        the operand is at 0x1, and 0x1 + 4 = 0x5
 00003  …
 00005  0f          Return   ◀── the jump leads here
```

The distance can be negative: the jump at the end of a `repeat` leads
backward.

### 3.2 Stack

The runtime has **one stack**, which holds both the values and the
frames of the blocks (`TGCStack`). An instruction takes its values from
the top of the stack, and it puts its result there.

The compiler follows one rule when it uses the stack:

> Every statement makes one value. Every block leaves one value.

The value of a statement does not stay on the stack: `StoreResult`
removes it and keeps it as `result`.

```
 set x to 10        PushLiteral 10       10
                    GetData              10
                    PopVariable x        10        x is set, the value stays
                    StoreResult          —         the value goes to `result`
```

The last statement of a block keeps a copy on the stack. This copy is
the value of the block:

```
 … PopVariable x, Dup, StoreResult       one copy goes to `result`, one stays
```

A block that has no value to leave gets a placeholder for the missing
value: `PushUndefined`. An `if` with no `else` part and a handler with
no statement are two such cases. The compiler writes the same
instruction in the place of an operand that the source does not have:

| Source                                        | What is missing                        |
|-----------------------------------------------|----------------------------------------|
| `return`, with no value                       | the value                              |
| `error number -128`                           | the message                            |
| `with transaction`, with no session           | the session                            |
| `script` … `end script`, with no name         | the name of the script object          |
| `script a` … `end script`, with nothing in it | the stored source of the script object |

[2.5](#25-two-kinds-of-script-objects) shows the code of the last two
cases.

The compiler also uses `Dup`, `GCSwap` and `Pop` inside one statement,
for a few forms of the language
([4.8](#48-forms-that-use-dup-gcswap-and-pop)). There, each copy is
used or removed before the statement ends. One form is an exception:
a global of the language as an end of a range, or as a side of the
test of a filter, leaves its copy on the stack.

### 3.3 Frames

The runtime must leave some blocks in order, the newest block first: a
`try`, a `repeat`, a `tell`, and the other blocks of the table below.
When such a block starts, it links a frame (`TUASFrameType`). The frames
form a chain, with the newest frame first.

| Frame          | Linked by          | Unlinked by                     |
|----------------|--------------------|---------------------------------|
| try            | `ErrorHandler`     | `EndErrorHandler`, or an error  |
| repeat         | `LinkRepeat`       | the test of the loop, or `Exit` |
| tell           | `Tell`             | `EndTell`                       |
| considerations | `Consider`         | `EndConsider`                   |
| timeout        | `BeginTimeout`     | `EndTimeout`                    |
| transaction    | `BeginTransaction` | `EndTransaction`                |

**An instruction that leaves a block does not name that block:**

* `Exit` unlinks the frames up to the nearest `repeat` frame. When no
  `repeat` frame is linked, the system reports an error.
* An error unlinks the frames up to the nearest `try` frame.
* An end instruction, such as `EndTell`, uses the newest frame as its
  own frame.

So the effect of such an instruction depends on the frames that are
linked when it runs. It does not depend on the position of the
instruction in the code.

The frames are on the same stack as the values. An end instruction finds
its frame at a fixed distance below the top of the stack:

```
 EndTell         target | frame | value           ──▶  value
 RepeatWhile     frame | value | condition        ──▶  frame            the loop continues
                                                  ──▶  value            the loop ends
 RepeatNTimes    frame | count | index | value
```

A block keeps the values that were pushed for it under its frame, until
it ends: the target of `Tell`, the two values of `Consider`, the number
of seconds of `BeginTimeout`, and the session of `BeginTransaction`.

An instruction that leaves a block removes more than the frame:

* `Exit` removes the `repeat` frame and all that is above it. One value
  stays: the value of the loop.
* An error removes the `try` frame and all that is above it. It leaves
  one thing on the stack, which `HandleError` takes.

### 3.4 Instruction set

The first byte selects the instruction. In the **Stack** column, the top
of the stack is on the right. The arrow `→` separates the values that
the instruction takes from the values that it leaves.

#### Values

| Byte     | Name                    | Operands     | Stack               | What it does                       |
|----------|-------------------------|--------------|---------------------|------------------------------------|
| 224–255  | `PushLiteral`           | in the byte  | → value             | literal `n`, the low four bits     |
| 97       | `PushLiteralExtended`   | literal      | → value             | the same, for a larger number      |
| 160–175  | `PushVariable`          | in the byte  | → value             | variable `n`                       |
| 93       | `PushVariableExtended`  | variable     | → value             |                                    |
| 176–191  | `PopVariable`           | in the byte  | value → value       | sets variable `n`: the value stays |
| 94       | `PopVariableExtended`   | variable     | value → value       |                                    |
| 192–207  | `PushGlobal`            | in the byte  | → value             | the global named by literal `n`    |
| 95       | `PushGlobalExtended`    | literal      | → value             |                                    |
| 208–223  | `PopGlobal`             | in the byte  | value → value       | sets that global                   |
| 96       | `PopGlobalExtended`     | literal      | value → value       |                                    |
| 98       | `PushParentVariable`    | depth, index | → value             | an entry of an enclosing scope     |
| 99       | `PopParentVariable`     | depth, index | value → value       | sets that entry                    |
| 41       | `PushMe`                |              | → value             | `me`                               |
| 42       | `PushIt`                |              | → value             | `it`                               |
| 101, 102 | `PushTrue`, `PushFalse` |              | → value             |                                    |
| 103      | `PushEmpty`             |              | → value             | the empty list                     |
| 104      | `PushUndefined`         |              | → place             | a placeholder for a missing value  |
| 105      | `PushMinus1`            |              | → number            |                                    |
| 106–109  | `Push0` … `Push3`       |              | → number            |                                    |
| 100      | `PushNext`              |              | → next              | for the `Continue` that follows    |
| 90       | `Pop`                   |              | value →             |                                    |
| 91       | `Dup`                   |              | value → value value |                                    |
| 92       | `GCSwap`                |              | a b → b a           |                                    |

#### Operators

| Byte  | Name                                                                                                                          | Stack                  |
|-------|-------------------------------------------------------------------------------------------------------------------------------|------------------------|
| 0–8   | `Equal`, `NotEqual`, `GreaterThan`, `GreaterThanOrEqual`, `LessThan`, `LessThanOrEqual`, `StartsWith`, `EndsWith`, `Contains` | a b → value            |
| 30–37 | `Add`, `Subtract`, `Multiply`, `Divide`, `Quotient`, `Remainder`, `Power`, `Concatenate`                                      | a b → value            |
| 38    | `Coerce`: `value as type`                                                                                                     | value type → value     |
| 39    | `Negate`                                                                                                                      | value → value          |
| 11    | `Not`                                                                                                                         | value → value          |
| 9, 10 | `And`, `Or`, with a branch to the end of the right side                                                                       | left → left, or left → |

`And` and `Or` jump over their right side when the left side is enough
to decide the result. In that case (`left → left`), the left side stays
on the stack as the value. In the other case (`left →`), the left side
is removed, and the right side then makes the value.

#### Data

| Byte   | Name               | Operands | Stack                            | What it does                               |
|--------|--------------------|----------|----------------------------------|--------------------------------------------|
| 40, 69 | `GetData`          |          | value → value                    | the value of an AppleScript reference      |
| 70     | `SetData`          |          | a b → value                      | `set` on such a reference: the value stays |
| 71     | `CopyData`         |          | a b → result                     | `copy`                                     |
| 81     | `Clone`            |          | value → value                    | a copy of a value                          |
| 17     | `ObjectAliasQuote` |          | value → value                    | `a reference to …`                         |
| 118    | `MakeVector`       |          | items… count → value             | a list of `count` items: `{a, b}`          |
| 13     | `MakeList`         |          | items… count → value             | a linked list of `count` items: `[a, b]`   |
| 14     | `MakeRecord`       |          | labels and values… count → value | `count` is twice the number of fields      |
| 44–55  | `MakeObjectAlias`  |          | 1 to 4 values → value            | an object specifier: see below             |
| 56–68  | `MakeComp`         |          | a b → value                      | a test inside `whose`                      |

The byte of `MakeObjectAlias` gives the form of the specifier:

| Byte | Form      | Source                    | Values taken                    |
|------|-----------|---------------------------|---------------------------------|
| 44   | property  | `name of x`               | container, property             |
| 45   | every     | `every item of x`         | container, class                |
| 46   | some      | `some item of x`          | container, class                |
| 47   | index     | `item 3 of x`             | container, class, index         |
| 48   | key       | `window id 7 of x`        | container, class, key, key form |
| 49   | whose     | `every item of x whose …` | object, test                    |
| 50   | range     | `items 2 thru 4 of x`     | container, class, from, to      |
| 51   | before    | `window before window 2`  | other object, class             |
| 52   | after     | `window after window 1`   | other object, class             |
| 53   | beginning | `beginning of x`          | container                       |
| 54   | end       | `end of x`                | container                       |
| 55   | middle    | `middle item of x`        | container, class                |

The values are listed from the lowest one to the top of the stack. For
`before` and `after`, the lowest value is the other object: `window 2`
in `window before window 2`. For `whose`, the lowest value is the
object that is filtered: `every item of x`.

For `property`, one form of compiled code has no container: the word of
a command as a target
([4.11](#411-the-word-of-a-command-as-a-target)).

The key form is a constant of eight characters: the enumeration `kfrm`,
then `ID  ` for `id`, `name` for `named`, or `indx` for `index`. So
`window id 7 of x` has the constant `kfrmID  `. A property with a name
of the script is pushed as a user identifier: `alpha of x`.

The byte of `MakeComp`, minus 56, gives the test:

* 0 to 8 are the nine comparisons, in the order of the bytes 0 to 8 of
  the operators;
* 9 is `and`, and 10 is `or`;
* 11 is `not`, which takes one value;
* 12 (the byte 68) is not a test, but the system still takes two values
  for it (`_UASScriptSize`). No compiled script that was seen has this
  byte.

#### Calls and statements

| Byte | Name                    | Operands | Stack                                            | What it does                                 |
|------|-------------------------|----------|--------------------------------------------------|----------------------------------------------|
| 12   | `MessageSend`           | literal  | target arguments… count → value                  | a command, or a call with labeled parameters |
| 43   | `PositionalMessageSend` | literal  | target arguments… count → value                  | a call `f(a, b)`                             |
| 16   | `Continue`              | literal  | receiver arguments… count next parameter → value | `continue f …`                               |
| 74   | `PositionalContinue`    | literal  | the same                                         | `continue f(a, b)`                           |
| 79   | `StoreResult`           |          | value →                                          | ends a statement: the value becomes `result` |
| 80   | `GetResult`             |          | → result                                         | pushes the value of `result`                 |
| 15   | `Return`                |          | value →                                          | leaves the function                          |
| 21   | `Error`                 |          | me parts… count message →                        | `error "…" number n`                         |

`GetResult` is not the code of the word `result`. The compiler reads
that word as a global ([2.4](#24-names-four-ways-to-reach-a-value)). It
writes `GetResult` for the last line of a block, when that line is an
empty line or a comment ([4.1](#41-blocks)).

**The count is a value on the stack:** The compiler pushes it just
before the instruction, with `Push2` or with a literal that is a number.
The system uses whatever value is there as the count (`BCMakeList`).

For an `error` statement with no message, the compiler pushes the
placeholder of `PushUndefined` in the place of the message, just before
`Error`. The tool reports an `Error` whose placeholder is not just
before it.

The literal of a call is its name: a user identifier for a handler of
the script, or the event of a command. The values of a call are these,
from the lowest one to the top:

```
 f(a, b)                           PositionalMessageSend "f"
   target, a, b, 2                 the target is `it`, or `x` in `x's f(a, b)`

 f of x above y given k:v          MessageSend "f"
   x, 'abve', y, "k", v, 4         the direct parameter is in the place of the target

 display dialog "x" buttons b      MessageSend «display dialog»
   "x", 'btns', b, 2

 beep                              MessageSend «beep»
   it, 0                           no direct parameter: `it` is in its place
```

* **Labeled arguments:** Each one is two values: its label, then its
  value. The label is a code for a preposition and for a parameter of a
  command. It is a user identifier for a label after `given`. The count
  is the number of labels and values together.
* **`with` and `without`:** A label after `with` has the value `true`.
  A label after `without` has the value `false`.
* **The direct parameter:** It is not counted. When the call has none,
  the compiler pushes `it` in its place. A direct parameter can be a
  class alone, which is a code like a label. It is still the lowest
  value, and the labels start after it:

  ```
   make login item at end            MessageSend «make»
     'logi', 'insh', end of it, 2    the class `login item`, then one label and its value
  ```

`continue` has the same values, and two more. The receiver `me` is the
lowest value, and `PushNext` pushes one value after the count. The
direct parameter is on top:

```
 continue f(a, b)                  PositionalContinue "f"
   me, a, b, 2, next, it

 continue f of x by y              Continue "f"
   me, 'by  ', y, 2, next, x

 continue quit                     Continue «quit»
   me, 0, next, it

 continue f()                      Continue "f"
   me, 0, next, it
```

A call with no parameter, `continue f()`, is compiled with `Continue`,
not with `PositionalContinue`.

`Error` takes `me`, then a label and a value for each part of the
statement, then their count, then the message. The labels are the codes
`errn` (`number`), `erob` (`from`), `errt` (`to`) and `ptlr`
(`partial result`):

```
 error "x"                PushMe, Push0, PushLiteral "x", Error
 error "x" number 42      PushMe, PushLiteral 'errn', PushLiteral 42, Push2, PushLiteral "x", Error
 error number -128        PushMe, PushLiteral 'errn', PushLiteral -128, Push2, PushUndefined, Error
```

#### Blocks

| Byte | Name                 | Operands         | What it does                                               |
|-----:|----------------------|------------------|------------------------------------------------------------|
|   29 | `TestIf`             | branch           | takes a value; when the value is false, goes to the branch |
|   89 | `Jump`               | branch           | goes to the branch                                         |
|   23 | `LinkRepeat`         | branch           | links a repeat frame, which holds the end of the loop      |
|   24 | `RepeatNTimes`       |                  | the test of `repeat n times`                               |
|   25 | `RepeatWhile`        |                  | the test of `repeat while`                                 |
|   26 | `RepeatUntil`        |                  | the test of `repeat until`                                 |
|   27 | `RepeatInCollection` | variable         | the test of `repeat with x in list`: sets the variable     |
|   28 | `RepeatInRange`      | variable         | the test of `repeat with i from a to b`: sets the variable |
|   22 | `Exit`               |                  | `exit repeat`: leaves the nearest repeat frame             |
|   20 | `ErrorHandler`       | branch           | links a try frame, which holds the address of `on error`   |
|   87 | `EndErrorHandler`    | branch           | unlinks the try frame, and goes past the `on error` part   |
|   88 | `HandleError`        | literal, literal | the start of `on error`: gives the error to variables      |
|   18 | `Tell`               | word             | takes the target, and links a tell frame                   |
|   85 | `EndTell`            |                  | unlinks the tell frame: the value of the block stays       |
|   19 | `Consider`           | branch           | `considering` and `ignoring`: takes two values             |
|   86 | `EndConsider`        |                  |                                                            |
|  110 | `BeginTimeout`       |                  | `with timeout`: takes the number of seconds                |
|  111 | `EndTimeout`         |                  |                                                            |
|  112 | `BeginTransaction`   | branch           | `with transaction`: takes the session, or a missing value  |
|  113 | `EndTransaction`     |                  |                                                            |
|   82 | `Of`                 | branch           | makes the top value the target of the code that follows    |
|   84 | `EndOf`              |                  | ends that scope                                            |

`Consider` takes two lists: the list of the attributes that are
considered and, above it, the list of the attributes that are ignored.
An attribute is a constant of eight characters: `cons`, then its code.
The compiler writes `PushEmpty` for a list with no attribute:

```
 considering case      PushLiteral {'conscase'}, PushEmpty, Consider
 ignoring case         PushEmpty, PushLiteral {'conscase'}, Consider
```

The system does not read the operand of five instructions: `Tell`,
`Consider`, `Of`, `BeginTransaction` and `MatchLiteral`. The runtime
continues after the two bytes. So these operands are only for a reader
of the code, and a block ends at its end instruction, wherever the
operand leads.

* **`Tell`:** The compiler writes in this word the distance from the
  operand to the `EndTell` of the block, as it does for a branch
  (`UASTell_Compile`). The runtime adds 2 to its position, and it does
  not read the word (`BCTell`).
* **`Consider`:** In compiled code, the operand leads to the instruction
  after `EndConsider`. The tool reports an `EndConsider` that is at
  another address.
* **`BeginTransaction`:** In the compiled scripts of this project, the
  operand leads to `EndTransaction`.

`Of` keeps the old value of `it` on the stack, under the container
(`BCOf`). The code of the scope takes the container. `EndOf` removes
what `Of` kept, and the value of the scope stays.

#### Definitions

| Byte | Name              | Operands | What it does                                                       |
|-----:|-------------------|----------|--------------------------------------------------------------------|
|   75 | `DefineActor`     | literal  | creates a script object: runs the init function of the literal     |
|   83 | `EndDefineActor`  |          | follows `DefineActor`                                              |
|   76 | `DefineProcedure` | literal  | gives the handler of the literal to the object that runs this code |
|   77 | `DefineClosure`   | literal  | the same                                                           |
|   78 | `DefineProperty`  | literal  | `property parent : x` of an object created in a handler            |
|  117 | `MatchLiteral`    | literal  | no effect on the stack                                             |

AppleScript calls a script object an actor: `DefineActor` creates one.
The stack of these instructions:

| Name                               | Stack                |
|------------------------------------|----------------------|
| `DefineActor`                      | name source → object |
| `EndDefineActor`                   | no effect            |
| `DefineProcedure`, `DefineClosure` | → value              |
| `DefineProperty`                   | value → value        |

For `DefineActor`, the name and the stored source are each a literal,
or the placeholder of `PushUndefined` when there is none
(`BCDefineActor`): see [2.5](#25-two-kinds-of-script-objects). The
value that `DefineProcedure`, `DefineClosure` and `DefineProperty`
leave is the value of their statement.

For `DefineProperty`, the value of the parent is on the stack, and the
literal is the code `pare`:

```
 property parent : a      PushParentVariable 1, 1      the value: `a`
                          DefineProperty 'pare'
                          StoreResult
```

#### Bytes without an instruction

| Byte                     | What the system does                             |
|--------------------------|--------------------------------------------------|
| 72, 73, 114–116, 128–159 | nothing: execution continues (`BCUndefined`)     |
| 119–127                  | no operation (`BCGetOperation`): execution stops |

## 4. What the compiler always writes

The compiler writes the syntax tree as code in the order of the source,
and it does not optimise (`UASConditional_Compile`,
`UASRepeatWithTest_Compile`, `UASErrorHandler_Compile`). So each kind of
statement always has the same form in the code, and a reader can find
the source from the code.

### 4.1 Blocks

```
 if        cond  TestIf→E  then part  Jump→END  E: else part, or PushUndefined  END:

 repeat    LinkRepeat→END  PushUndefined  TOP: Pop  body  Jump→TOP  END:
 while     LinkRepeat→END  PushUndefined  TOP: cond  RepeatWhile  body  Jump→TOP  END:
 n times   LinkRepeat→END  count  Push1  PushUndefined  TOP: RepeatNTimes  body  Jump→TOP  END:
 in list   LinkRepeat→END  list  count of it  Push1  PushUndefined  TOP: RepeatInCollection  body  Jump→TOP  END:

 try       ErrorHandler→H  body  EndErrorHandler→END  H: HandleError  body  END:

 and       left  And→END  right  END:

 tell      target  Tell  body  EndTell
           (the same for Consider, BeginTimeout and BeginTransaction with their end)

 using terms from      application  Pop  body
```

The same forms in the listing of a small handler. An arrow is a branch
that an instruction takes:

```
          00000  PushVariable x                             if x then
   ┌───── 00001  TestIf → 0xc
   │      00004  Push1, Push0, MessageSend log                  log 1
 ┌─┼───── 00009  Jump → 0x11                                else
 │ └────▶ 0000c  Push2, Push0, MessageSend log                  log 2
 └──────▶ 00011  StoreResult                                end if

          00012  LinkRepeat → 0x22                          repeat while x
          00015  PushUndefined
 ┌──────▶ 00016  PushVariable x
 │        00017  RepeatWhile
 │        00018  Push3, Push0, MessageSend log                  log 3
 │        0001d  Dup, StoreResult
 └─────── 0001f  Jump → 0x16                                end repeat
          00022  StoreResult

          00023  ErrorHandler → 0x2e                        try
          00026  PushLiteral 4, Push0, MessageSend log          log 4
 ┌─────── 0002b  EndErrorHandler → 0x38                     on error
 │        0002e  HandleError
 │        00033  PushLiteral 5, Push0, MessageSend log          log 5
 └──────▶ 00038  Return                                     end try
```

`LinkRepeat` and `ErrorHandler` take no branch. Each one keeps its
address in a frame ([3.3](#33-frames)): the end of the loop, where the
test of the loop goes when it is false, and the start of the `on error`
part, where an error goes.

These forms give four rules. With the rules for the parts of a block,
which follow them, they are the **shape** of compiled code:

1. **A `Jump` is in two places only: at the end of the first part of an
   `if`, and at the end of a `repeat`.** `exit repeat` is the
   instruction `Exit`, not a jump.
2. A branch leads forward, to the start of an instruction, and never
   past the end of its enclosing block. There is one exception: the jump
   at the end of a `repeat` leads backward, to the top of its own loop.
3. An end instruction closes the newest open block, and that block is of
   the kind of the instruction.
4. The last instruction is a `Return`, and every block ends before it.

The forms also give rules for the parts of a block:

* Every `repeat` ends with the `Jump` to its top. The top is the test of
  a loop that counts. For a loop without a test, and for a loop that
  tests a condition, it is the instruction after `PushUndefined`.
* A `repeat` has one test at most, and the test comes before every
  statement of the loop.
* `EndErrorHandler` is the last instruction before the `on error` part,
  and it leads past that part. `HandleError` is the first instruction
  of that part.
* `Exit` is inside a `repeat`.
* No statement is inside an expression: no instruction that ends a
  statement is in the right side of an `and` or of an `or`.
* The operand of `Consider` leads to the instruction after its
  `EndConsider`.

**The compiler does not remove code that never runs:** After a `return`
statement, it writes the same code as after any other statement: the
`StoreResult` of the statement, the end of each open block, and the
last `Return` of the function. For example, in a compiled script of
this project:

```
 on targetProbe()
     tell application "Finder"      PushLiteral, Tell
         return name of desktop     PushIt … GetData, Return
     end tell                       EndTell                     never reached
 end targetProbe                    Return                      never reached
```

So a function that ends with a `return` statement ends with `Return`,
`Return`. The same is true after `exit repeat` and after `error`: the
`Jump` that ends the first part of an `if` is still written after
`Exit` or `Error`.

The last `Return` is not a `return` of the source. It returns the value
of the last statement. A `return` of the source is a `Return` of its
own, before the last one. With no value, and in a handler with no
statement, `PushUndefined` is in the place of the value:

```
 on f(x)              on f(x)                on f(x)              on f(x)
     x + 1                return x + 1           return           end f
 end f                end f                  end f

 PushVariable x       PushVariable x         PushUndefined        PushUndefined
 Push1, Add           Push1, Add             Return               Return
 Return               Return                 Return
                      Return
```

**`using terms from`** has no end instruction. In a handler, its first
line pushes its application and removes it at once, and nothing closes
the block. It has one trace of its end. When the last line of a block
is an empty line or a comment, the compiler writes `GetResult` for
that line. A statement that is not the last one of its list is followed
by `StoreResult`. Every other block is closed between the two, by an
instruction or by the end of its code. So `GetResult` then
`StoreResult`, in one list of statements, is the end of a
`using terms from` block and nothing else:

```
 using terms from scripting additions      PushIt, PushLiteral 'osax', MakeObjectAlias, Pop
     log 1                                 Push1, Push0, MessageSend log, StoreResult
                                           GetResult
 end using terms from                      StoreResult
 log 2                                     Push2, Push0, MessageSend log
```

A block whose last line is a statement leaves no trace. When the block
is the last statement of its list, no `StoreResult` follows: the empty
line can as well be the one of the block around it, and the two sources
compile to the same code.

### 4.2 Loops

A loop keeps its values on the stack, above its frame:

```
 RepeatNTimes          count, index
 RepeatInRange         from, to, step
 RepeatInCollection    list, count, index
 RepeatWhile, Until    none: the condition is above the value
```

The compiler always starts the index at 1. For a list, it writes the
count as `count` of that same list. The runtime needs neither: it counts
from the index that it finds on the stack (`BCRepeatNTimes`), up to the
count that it finds there (`BCRepeatInCollection`).

For `repeat with i from a to b`, the compiler always stores a step. The
step is 1 when the source has no `by` part. So the tool prints the `by`
part only for another step: `repeat with i from 1 to 9 by 2`.

### 4.3 Errors

`on error msg number n` does not use the numbers of its variables. The
instruction `HandleError` has two literals: the name for the message,
and a record with the names for the other parts of the error. The
runtime finds each variable **by its name**, among the names of slot 5
(`BCHandleError` calls `BindArguments`). The compiler keeps a variable
for each of these names.

The record has one binding for each other part, in the order of the
source. The key of a binding is the code of the part:

| In the source      | Key    |
|--------------------|--------|
| `number n`         | `errn` |
| `from f`           | `erob` |
| `to c`             | `errt` |
| `partial result p` | `ptlr` |

```
                                   first literal    second literal
 on error msg number n from f      "msg"            {errn: "n", erob: "f"}
 on error number n                 nothing          {errn: "n"}
 on error number -128              nothing          {errn: -128}
 try … end try, with no on error   nothing          the empty list
```

When the line has no name for the message, the first literal holds
nothing. A `try` block with no `on error` line has the same
`HandleError`. The tool reads a binding with no code as the number.

Each of these names is a pattern, like a parameter
([2.3](#23-parameters)). So a part can also be a code identifier, a
value, a list or a record:

```
 on error quote number {a, b}
 on error 1
```

The compiler keeps a variable for a code identifier too. The tool reads
a code as a name when a variable of the function has that code for a
name, wherever the variable is in slot 5. When no variable has it, the
code is a value.

### 4.4 A name that becomes a variable

Three kinds of lines create a variable and give it a name:
`repeat with x …`, `on error x` and `script x`. From such a line on,
that name is a variable of the handler. This is true even when the
handler used the global of the same name before that line:

```
 global x
 set a to x              PushGlobal x          the global
 repeat with x in {1}    RepeatInCollection    a variable, from this line on
 return x                PushVariable          that variable
```

`repeat with x from …` and `on error x` do the same as the
`repeat with x in …` of this example.

A script object that a statement makes is the third kind. The
statement `script x` … `end script` always sets a variable of the
handler, also when a line `global x` is in the handler or outside the
handlers:

```
 global x

 on helper()
     set x to 1          PopGlobal x           the global
     script x            DefineActor, EndDefineActor
     end script          PopVariable           a variable, from this line on
     return x            PushVariable          that variable
 end helper
```

Without a `global` line, the compiler refuses a use of the name before
the statement (`set x to 1`, then `script x`), and it refuses
`local x` before it: "The x property is specified more than once."

The same is true when the name is a word that names a property
(`repeat with quote in …`, `on error tab`): the word is the global
before the line, and the variable after it.

For such a word, the compiler writes one more case: a property of a
script object that is defined in a handler. The properties are the
variables of the init function
([2.5](#25-two-kinds-of-script-objects)), and the word is the global
until the line of the property:

```
 script s
     property x : tab        PushGlobal 'tab '     the global
     property tab : 1        PopVariable           a variable, from this line on
 end script
```

With a plain name, the compiler refuses these two lines
(`property x : y`, then `property y : 1`): "The y property is specified
more than once."

These are the only cases where compiled code has a variable with the
name of a global that the same function uses.

### 4.5 A variable that a word names

The compiler reads a variable that a word names as it reads a property.
It adds `GetData` after `PushVariable` in the places where it reads a
reference automatically
([4.9](#49-where-the-compiler-reads-a-reference)). A variable with a
plain name gets no `GetData`:

```
 on f(tab, x)
     return {tab, x}       PushVariable 0, GetData, PushVariable 1, MakeVector
     set a to {tab, x}     PushVariable 0, PushVariable 1, MakeVector, GetData
     log tab               PushVariable 0
     log (get tab)         PushVariable 0, GetData
```

The raw form `«property tab »` compiles to the same code as the word.
So the tool prints the word, and it prints `get` only where the source
has it.

There is one exception: the word `return`. As a variable, it is never
followed by a `GetData` of its own, and its raw form `«property ret »`
is:

```
 on f(return)
     if return then …             PushVariable 0
     if «property ret » then …    PushVariable 0, GetData
```

`set` and `copy` read the value that they get, so the two forms compile
to the same code there. The tool prints `«property ret »` where the
variable was read for itself, and the word in every other place. A
statement cannot start with the word, so the tool prints such a
statement in parentheses: `(return & "a")`.

**A global of the language:** Thirteen codes are globals of the
language. The compiler reads the raw form of a property with one of
these codes as the global (`PushGlobal`), and every other code as a
property of `it`:

```
 'ascr'  AppleScript     'pi  '  pi          'spac'  space
 'days'  days            'quot'  quote       'tab '  tab
 'hour'  hours           'ret '  return      'week'  weeks
 'lnfd'  linefeed        'rslt'  result
 'min '  minutes         'scnd'  «property scnd»
```

A global follows the rules of this section. Its value is read with
`GetData` where the compiler reads a reference, and the word compiles
to the same code as the raw form. So the tool prints the word, and it
prints `get` where the source has it: `log (get tab)`. Before, it left
this `get` out, and the printed line compiled to another file.

Two globals have no such word:

* **`return`:** The word is never followed by a `GetData` of its own,
  as for the variable, and the raw form is. `osacompile` was asked for
  the two forms in 60 places. The raw form has one more instruction as
  the value of `return`, as an item of a list or of a record, between
  parentheses, after `get`, as a whole statement, as an index, and as
  the test or the count of `if` and of `repeat`. So the tool prints
  the raw form where the global was read for itself:
  `return «property ret »`. `a reference to return` is `return of me`
  for the compiler, so only the raw form is the global there. As an
  end of a range or a side of the test of a filter, the raw form has
  one instruction less, the `Pop` of the copy
  ([4.8](#48-forms-that-use-dup-gcswap-and-pop)).
* **`seconds`:** The word is a class, the unit of a duration: the
  compiler stores `PushLiteral 'scnd'` for it. Only the raw form is the
  global, so the tool prints `«property scnd»`.

**Where the word is a variable:** A word that names a property is the
property of `it` when it stands alone, in a handler and in the
statements of a script. It is a variable only where a statement makes
one, or under a line of the handler:

| The source has                                         | `set name to x` compiles to                                  |
|--------------------------------------------------------|--------------------------------------------------------------|
| nothing for the word                                   | `PushIt`, `PushLiteral 'pnam'`, `MakeObjectAlias`, `SetData` |
| `on f(name)`, `repeat with name in x`, `on error name` | `PopVariable`                                                |
| `local name`                                           | `PopVariable`                                                |
| `global name`, in the handler                          | `PopGlobal 'pnam'`                                           |
| `global name`, outside the handlers                    | the code of the first row: the word stays the property       |

A name of the user needs no line in a handler: `set y to x` makes a
variable. For a word, the line is the only way, so the tool prints it:

* **`local`:** A variable with a code that no parameter, no `repeat`
  and no `on error` names was in a `local` line. So was a variable
  that the code sets or reads before its `repeat` or its `on error`:
  before that statement, the word is still the property. The compiler
  refuses the line for a global of the language:
  `Can’t declare pi as both a local and global variable.`
* **`global`:** A code that the handler reads with `PushGlobal` was in
  a `global` line of that handler, but for the thirteen globals of the
  language. A line outside the handlers does not make the word a
  global. So a run handler with such a code is printed as `on run` …
  `end run`, with the line inside. In a script object that a statement
  makes, the line is printed first in the object: there it counts for
  the values of the properties.
* **`its`:** Beside a variable or a global of the handler with the
  same word, the word alone is that variable. So the property of `it`
  keeps `its`:

  ```
   on f(name)
       return {name, its name}
           name        PushVariable 0
           its name    PushIt, PushLiteral 'pnam', MakeObjectAlias
  ```

  In a script object that a statement of the handler makes, the word
  is the property again, in the values of the properties and in the
  handlers: the compiler does not reach a variable of the handler by
  its word there. So the tool prints `name` for the property there.

Before these rules, the tool printed no line for a word, and `name`
for `its name` beside a variable. The printed source then compiled to
another file. `osacompile` was asked for 15 forms of these lines with
each of the 115 words: 1725 sources. It takes 1669 of them, and each
one compiles back to the same file. It refuses the other 56: a `local`
line for one of the twelve words of the globals of the language, and
`set path to x`.

### 4.6 Function class and the `global` line

A function is stored with class 16 or with class 17. The rule is:

> A function has class 17 when a function nested in it uses a name of
> its scope, or of a scope further out. Such a name is a variable of
> that scope, or a global whose `global` line is in that scope.

So three kinds of functions take part:

* the function that owns the name has class 17;
* every function between the owner and the function that uses the name
  has class 17 too;
* the function that uses the name does not get class 17 for this use.

For a variable, the code says the same thing. The inner function reads
the variable with `PushParentVariable`, and the depth says how many
scopes further out the variable is.

```applescript
on t(v)                 -- 17: the owner of `v`
    script s            -- 17: the init function of s is between them
        on show()       -- 16
            return v    -- PushParentVariable depth 2, index 0
        end show
    end script
end t
```

For a global, the code says nothing. A `global` line makes no
instruction, and `PushGlobal` finds the global by its name, wherever the
line is. **The class is the only trace of the place of the `global`
line.**

With the line in `t`, and the name used in `s`:

```applescript
on t()                    -- 17
    global g
    script s              -- 16
        property c : g
    end script
end t
```

With the line in `s`, and the name used in `s`:

```applescript
on t()                    -- 16
    script s              -- 16
        global g

        property c : g
    end script
end t
```

The table below gives the classes that were measured with small scripts.
In these scripts, `s` is a script object defined in the handler `t`, and
`show` is a handler of `s`. An empty cell means that the script has no
such function.

| What is used                                 | Where it is used  | `t` | init of `s` | `show` |
|----------------------------------------------|-------------------|----:|------------:|-------:|
| a parameter or a variable of `t`             | a property of `s` |  17 |          16 |        |
| a parameter of `t`                           | `show`            |  17 |          17 |     16 |
| a property of `s`                            | `show`            |  16 |          17 |     16 |
| a global declared at the top level or in `t` | `t` itself        |  16 |             |        |
| a global declared at the top level or in `t` | a property of `s` |  17 |          16 |        |
| a global declared at the top level or in `t` | `show`            |  17 |          17 |     16 |
| a global declared in `s`                     | a property of `s` |  16 |          16 |        |
| a global declared in `s`                     | `show`            |  16 |          17 |     16 |
| a global declared in `show`                  | `show` itself     |  16 |          16 |     16 |

A `global` line at the top level of the script and a `global` line in
the outermost handler give the same file, byte for byte.

So a reader can put the `global` line back in its place:

1. Start from the function that uses the name.
2. Go outward, from one enclosing function to the next, while the
   enclosing function has class 17 and has no variable of that name.
3. The line is in the last function that is reached.

A tool that prints the line in another place prints a source that
compiles to the same code, but not to the same file.

Step 2 has one case that the tool does not print right. The enclosing
function can get a variable of that name later, from a statement
`script g` ([4.4](#44-a-name-that-becomes-a-variable)):

```applescript
global g

on t()                    -- 17
    script q
        on show()
            return g      -- the global: `t` has no variable `g` yet
        end show
    end script
    script g              -- from here on, `g` is a variable of `t`
    end script
end t
```

The tool stops at `t`, which has a variable of that name, and prints
the line `global g` in `q`. The printed source compiles to the same
code, but `t` has the class 16. This is a known limit.

A `global` line outside the handlers makes no instruction either. Its
only trace is the link in slot 0 of the table of a script object
([2.1](#21-tables)):

```
 global g                        script s
                                     on f() … end f
 script s                        end script
     on f() … end f
 end script                      on helper()
                                     global g
 on helper()                         return g
     return g                    end helper
 end helper
```

`helper` reads `g` with `PushGlobal` in both scripts. On the left, the
table of `s` has the link. On the right, it has none.

The rule for the link was measured with some fifty small scripts:

> The script objects of a table have the link when a function inside
> that table finds a name through the table: a name of the table, or of
> a table further out.

A function finds three kinds of names in this way:

* **A property or a script object of a script around:** A handler reads
  it with `PushParentVariable`, so the code shows the use.
* **A name in the value of a property of a script object:** An example
  is `property parent : Shape`, where `Shape` is a script object of the
  script around. The compiler makes this value when it compiles the
  source, so no instruction reads the name. But the file stores a
  script object, a handler, a list, a record, a text, a date or raw
  data once, and the two places hold the same stored object. The
  property used the name when the other place comes first in the
  source. The name can be inside a list or a record,
  `property sides : {base, 1}`, and it can give a part of a value,
  `property side : item 1 of base`.
* **A global whose `global` line is outside the handlers:** The code
  does not show this use. `PushGlobal` is the same with a `global` line
  in the handler.

The search goes from the function to the place of the name, one table
after the other. Every table on that way gets the link in its script
objects:

```
 global g              the script objects of the script have the link
 script s              the script objects of s have the link
     script u
         on f()
             return g
```

With the line in `s`, the search ends there: `u` has the link and `s`
has none.

A handler that has its own `global` line finds the name in itself. It
makes no link:

| Line outside the handlers | Line in `helper` | Link of `s` |
|---------------------------|------------------|-------------|
| `global g`                | none             | yes         |
| `global g`                | `global g`       | no          |
| none                      | `global g`       | no          |

The statements at the top level of the script are a function too. With
the line `global g`, the statement `set g to 1` makes the link. Without
the line, it makes none. A call of a handler, `helper()`, makes no
link.

So, when the script objects of a table have the link and the first two
kinds of names do not explain it, a `global` line does. The tool then
prints a `global` line outside the handlers:

* **Place:** The line is in the outermost table whose script objects
  have this link. One line there explains the link of every table on
  the way to the handler.
* **Names:** The line names the globals that the handlers of the
  script objects use. When they use none, it names the globals that
  the handlers of that level use.
* **Handlers under the line:** A handler that finds the name through
  the line gets no `global` line of its own for that name: with its own
  line, it would make no link. A handler keeps its own line when a
  table on the way has script objects with no link.
* **A property of that name:** In a script object that has a property
  of that name, the word is the property. A handler there that uses the
  global keeps its own line.
* **A variable of that name:** Under the line, a variable of a handler
  that has a name of the line would be the global. So the tool gives
  such a handler a `local` line for the name. The source can also have
  the handler before the `global` line, with no `local` line: the two
  sources compile to the same file, so the tool cannot tell which one
  it was. A parameter of that name stays a parameter, with no line.
* **A script object of that name:** A script object that a statement
  makes, `script g` … `end script`, is a variable of its handler under
  the line too ([4.4](#44-a-name-that-becomes-a-variable)). The handler
  needs no `local` line, and the compiler refuses one. So the name can
  be in the line.
* **Names that stay out of the line:** A variable of the statements of
  a script has no `local` line that was measured. The tool leaves such
  a name out of the line. The source then compiles to the same code,
  but the script object has no link.

A property can also hold a number of the script around:
`property sides : base`, where `base` is 3. A number is not a stored
object, so the file shows nothing of the name. The tool prints the
value there, and the printed source has no name to find. The `global`
line then makes the link again, when the script uses a global.

**A link that the tool cannot explain:** When the number is the only
thing that the script object takes from the script around, and the
script uses no global, nothing in the file says why the link is there:

```applescript
property base : 3

script Square
    property sides : base          -- printed `property sides : 3`
    property area : base * base    -- printed `property area : 9`
end script
```

The tool prints the values, and the printed source compiles to the
same code and the same values, but `Square` has no link: slot 0 of its
table is empty. This is a known limit. The same is true for every
value that is not a stored object, and for a value that the compiler
works out from the name:

| What the property takes by a name                     | In the file                | The link in the printed source |
|-------------------------------------------------------|----------------------------|--------------------------------|
| a list, a record, a text, a date, raw data            | the same stored object     | kept: the tool prints the name |
| an integer, a real, a boolean, a constant             | the value again            | lost                           |
| a value worked out from a name: `base * 2`, `{base}`  | the result                 | lost                           |
| any of them, with `base of me`                        | no link in the source      | none to keep                   |
| a number, beside another name or a global of the line | the link has another cause | kept                           |

The tool could print the name of a property around that has the same
value. But two properties can have the same value, and a value like 9
has no name at all. So the tool does not guess: it prints what the
file holds.

### 4.7 `tell` blocks that the compiler adds

A `use` line gives the words of what it names to the whole script.
Where the source uses such a word for a command, the compiler sends the
command to what the line names. It does that with a `tell` block that
is not in the source:

| `use` line                              | In the source    | The target of the added block       |
|-----------------------------------------|------------------|-------------------------------------|
| `use scripting additions`               | `ASCII number c` | `current application`               |
| `use application "Finder"`              | `reveal x`       | `application "Finder"`              |
| `use application id "com.apple.finder"` | `reveal x`       | `application id "com.apple.finder"` |
| `use script "Tools"`                    | `frobnicate 3`   | `script "Tools"`                    |

```
 ASCII number c           PushLiteral «current application»
                          Tell
                          PushVariable c, Push0, MessageSend «ASCII number»
                          EndTell
```

The block holds one command and nothing else. It can be in the middle
of an expression. Its value is then one value of the statement:
`total + (ASCII number c)`. In a script without a `use` line, the
compiler adds no such block.

For the scripting additions, the compiler of macOS 27.2 was asked with
one handler for each of the 48 commands of Standard Additions. It adds
the block around five commands, and around no other command:

| Command           | Event      |
|-------------------|------------|
| `ASCII character` | `sysontoc` |
| `ASCII number`    | `sysocton` |
| `offset`          | `sysooffs` |
| `random number`   | `sysorand` |
| `round`           | `sysorond` |

These are the five commands that the file `Info.plist` of
`StandardAdditions.osax` declares with the context `Any`, under
`OSAXHandlers` and `Events`: every process can answer them. The other
commands have the context `Process`, `User` or `Machine`, and they get
no block. `do shell script "x"` and `display dialog "x"` compile to the
same code with the line `use scripting additions` and without it.

So a block for `current application` around another command is a block
of the source, also when it holds that command and nothing else:

```applescript
use scripting additions

tell current application
    do shell script "x"
end tell
```

A block of the source can also be around a block of the compiler. The
compiler adds one block for one command:

```
 tell current application         PushLiteral «current application», Tell
     ASCII number c               PushLiteral «current application», Tell, …, EndTell
 end tell                         EndTell
```

For an application and for a script library, the compiler was asked
with 66 sources for the Finder, and with the sources of a library. It
adds the block in two cases:

* **The word of the command:** Only the application, or the library,
  gives the word of the command: `reveal x`, `eject x`, `update x`,
  `frobnicate 3`.
* **A class as what the command gets:** The direct parameter, or the
  parameter `new` of `make`, is a class alone, and only the application
  gives its word: `open folder`, `count folder`, `make new folder`.

It adds none in these cases:

* a command of the language with another value: `open x`,
  `count folders of x`;
* a class inside another value: `make new item at folder 1 of x`,
  `open {folder}`;
* a class in another parameter: `move x to folder`;
* a raw form: `«event fndrmvis» x`, `make new «class cfol»`;
* a command inside a `tell` block for the same application.

A word that two `use` lines give does not compile: "“sleep” is
ambiguous because it is imported from application "Finder" and
application "System Events". (-2780)".

**What the tool prints:** When the tool knows the word, it prints the
command alone, as the source has it. The compiler then adds the same
block again. For `current application`, the tool prints alone only the
five commands of the table above. It prints every other block for
`current application`, and a block that is around a block of the
compiler. A word of a script library is known when the tool learned the
library ([6.4](#64-what-terminology-learn-reads-and-writes)). When the
word is not known, the command cannot be printed alone: its raw form
gets no block. The tool then prints the block:

| Where the command is                          | What the tool prints                                      |
|-----------------------------------------------|-----------------------------------------------------------|
| alone in a statement                          | `tell script "Tools"` … `«event LibXFrob» 3` … `end tell` |
| the first value of a statement that runs once | the same block before the statement, which takes `result` |
| any other place                               | `(tell script "Tools" to «event LibXFrob» 3)`, in place   |

The first form compiles to the same file. The second form is other
code that gives the same value. The third form does not compile: the
compiler accepts no `tell` in an expression. The tool reports the
second and the third form, and in strict mode it stops there.

**A command with no block:** The rule also works the other way. A
command whose word would make the compiler add a block, found with no
block around it, was written another way:

* with its code: `«event fndrmvis» x`, `make new «class cfol»`. The
  tool keeps the code.
* after the name of its library: `tools's (frobnicate 3)`, with
  `use tools : script "Tools"`. The compiler pushes `tools` and removes
  it at once (`PushParentVariable`, `Pop`), then it sends the command
  to `it`. The tool prints this form again.

**Containers:** The line `use application "Finder"` also makes the
compiler name the application where the script uses a class or a
property of it, outside a `tell` block for that application:

| In the source                                      | Compiled as                                       |
|----------------------------------------------------|---------------------------------------------------|
| `name of Finder window 1`                          | `name of Finder window 1 of application "Finder"` |
| `startup disk`, inside `tell application "Safari"` | `startup disk of application "Finder"`            |

With `use application id "com.apple.finder"`, the container is
`application id "com.apple.finder"`. These containers are in the code
like any other target, so the tool prints them
([7.3](#73-what-is-known-to-differ-from-apples-tools)). The compiler
does not name the application in every place: in the same test script,
`set b to home` gets no application.

### 4.8 Forms that use `Dup`, `GCSwap` and `Pop`

Some forms of the language use one value in several parts of one
statement. For these forms, the compiler copies the value with `Dup`,
changes the order of the two top values with `GCSwap`, and removes a
copy with `Pop`. When the statement ends, no copy is left on the stack.

**A pattern:** The compiler has no instruction for a pattern.
`set {a, b} to x` keeps the value on the stack, and gives one part of
it to each name:

```
 set {a, {b, c}} to x
   PushVariable x, GetData            the value
   Dup, item 1, GetData               item 1 of the value
     PopVariable a, Pop
   Dup, item 2, GetData               item 2 is kept for its own parts
     Dup, item 1, GetData
       PopVariable b, Pop
     Dup, item 2, GetData
       PopVariable c, Pop
     Pop                              item 2 is removed
   StoreResult                        the value becomes `result`
```

Here `item 1` is `PushLiteral 'cobj'`, `Push1`, `MakeObjectAlias`. In a
record pattern, `{name:a}`, the part is a property:
`PushLiteral 'pnam'`, `MakeObjectAlias`. `copy x to {a, b}` has the
same code, with `Clone` before each `PopVariable`.

A name of a pattern can be a reference, like `name of y`. The compiler
then writes the reference above the part, and the part has no
`GetData`. `SetData` stores the part, in the place of `PopVariable`.
For `copy`, `CopyData` copies it, and there is no `Clone`:

```
 set {name of y, a} to x
   PushVariable x, GetData
   Dup, item 1                                             item 1 of the value
     PushVariable y, PushLiteral 'pnam', MakeObjectAlias   name of y
     SetData, Pop                                          `copy`: CopyData, Pop
   Dup, item 2, GetData
     PopVariable a, Pop                                    `copy`: Clone, PopVariable a, Pop
```

`CopyData` leaves a result, as it does for a statement
([3.4](#34-instruction-set)). Here `Pop` removes it, and the value that
`Dup` kept stays for the next part. No other compiled code that was
seen has `Pop` after `CopyData`.

**Several parts of one object:** In `{length, class} of x`, the
compiler computes `x` once, and each item uses a copy of it:

```
 {length, class} of x
   PushVariable x
   Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap      length of x, under x
   Dup, PushLiteral 'pcls', MakeObjectAlias, GCSwap      class of x, under x
   Pop                                                   x is removed
   Push2, MakeVector
```

The same list with a container for each item,
`{length of x, class of x}`, has no `Dup`.

An item is not always a property of the object. `osacompile` was asked
for 5,130 lists and records of this form, and it compiled 4,615 of
them. What the compiler writes for an item, after `Dup`:

| The item in the source                      | Code of the item                        | What the item is                |
|---------------------------------------------|-----------------------------------------|---------------------------------|
| `length`, `word 1`, `tab`, `y`              | the code of the part, with no container | a part of the copy              |
| `name of word 1`, `(length of y)`           | the same, one part after the other      | a part of a part                |
| `it`                                        | nothing                                 | the copy itself                 |
| `beginning`, `word before it`               | `MakeObjectAlias`                       | a place in the copy             |
| `text 1 thru it`, `word 1 whose length > 2` | the code of the range or of the filter  | a range or a filter of the copy |
| `{it, length}`, `{a:it}`                    | the same form again, with its own `Pop` | a list or a record of parts     |
| `count`, `count words`, `current date`      | `Push0`, `MessageSend`                  | a command that gets the copy    |
| `f(it, y)`, `g to y`                        | the arguments, then the call            | a handler that gets the copy    |

A word in this place is the name of a part: `tab` is a property of the
copy here, and so is the name `y` of a variable. In `f(it, y)`, the
copy is the owner of the handler, and the `it` in the parentheses is
the target of the `tell` block (`PushIt`). In `g to y`, a handler with
labels, the copy is the direct parameter. A value is not an item: the
compiler refuses `{3, length} of x`, and it refuses an item that is a
text, `me`, `(get it)`, an operation, a coercion or `a reference to`.

A record has the same form. Each label is pushed first, and `GCSwap`
puts it under the object:

```
 {a:length, b:it} of x
   PushVariable x
   PushLiteral "a", GCSwap                               the label, under x
   Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap      length of x, under x
   PushLiteral "b", GCSwap
   Dup, GCSwap                                           x itself, under x
   Pop                                                   x is removed
   PushLiteral 4, MakeRecord
```

The tool knows the form from its `Pop`. This `Pop` is just before the
count, and it removes an object that every item is made from: the very
same object, not one that is written the same way
(`State.sharedContainer`, `State.isMade`). The printer then does not
name this object in the items (`SourceFormatter.partsOfObject`). The object
itself is `it`, and a part of it has no ` of x`:

```
 {length, it} of x                  {length of x, x} is other code:
 {length, name of word 1} of x      `x` is read for each item
 {beginning of it, word before it} of x
 {(count it), length} of x
 {(current date), length} of x      the command has no direct parameter
 {it's f(it, y), (g of it to y)} of x
```

A command gets the copy in the place of its direct parameter. The
tool writes `it` there, but not for a command whose dictionary gives
it no direct parameter: `current date it` does not compile. The owner
of a handler is `it` also when the object is `me`: the compiler
refuses `{my f(1), length} of me`.

When the object is the target of a `tell` block, the source names it:
`{length, it} of it`. Without `of it`, the compiler writes `PushIt`
for each item, and no `Dup`. A call keeps no value for this target, so
a command in such a list has no `it`: `{(count), length} of it`. A
list of parts can also be an end of a range. Its object is then the
copy that the range made for this end, which is the container of the
range: `text 1 thru {length} of x`.

Before, the tool knew the form only for a list whose items were all
properties or elements of the object. It printed the other lists, and
every record, with the object in each item. For `{it, it} of word 1 of x`
it printed `{word 1, word 1} of x`, and for `{current date} of x` it
printed `{(current date x)}`, which does not compile. Each of the
other lines compiles to another file. All the 4,615 forms are now
printed as a text that compiles back to the same file.

**A range:** The compiler keeps the container twice while it computes
the two ends. An end that is a number does not use its copy, so the
copy is removed at once. An end that is an object takes its copy as
its container:

```
 items 2 thru 4 of x
   PushVariable x, Dup
   PushLiteral 'cobj', GCSwap
   Dup, Pop, Push2                                       the first end: a number
   GCSwap, Pop, PushLiteral 4                            the second end: a number
   MakeObjectAlias                                       range

 text from word 1 to word 2 of x
   PushVariable x, Dup
   PushLiteral 'ctxt', GCSwap
   Dup, PushLiteral 'cwor', Push1, MakeObjectAlias       word 1 of x
   GCSwap, PushLiteral 'cwor', Push2, MakeObjectAlias    word 2 of x
   MakeObjectAlias                                       range
```

The first end is written between `Dup` and `GCSwap`, and the second
end between `GCSwap` and the last `MakeObjectAlias`. What the compiler
writes for an end depends on what the end is. `osacompile` was asked
for 2,178 pairs of ends, inside a `tell` block:

| The end in the source                   | Code of the end                         | What the end is                    |
|-----------------------------------------|-----------------------------------------|------------------------------------|
| `3`, `y`, `(length of x)`, `(get tab)`  | `Pop`, then the code of the value       | a value: the copy is removed       |
| `word 2`, `length`, `(its length)`      | the code of the part, with no container | a part of the copy                 |
| `it`                                    | nothing                                 | the copy itself                    |
| `(get it)`                              | `Pop`, `PushIt`                         | the target of the `tell` block     |
| `tab`, `pi`, `(tab)`, `«property ret »` | `PushGlobal`                            | a global of the language: no `Pop` |
| `return`, a global of the script        | `Pop`, `PushGlobal`                     | a value                            |

So inside a range, a part with no container is a part of the container
of the range, and `it` is this container. The tool prints an end as
the compiler reads it:

```
 text 1 thru length of x              a part of x
 text from word 1 to 3 of x           `from` and `to`: the first end is a part
 items 1 thru it of x                 x itself
 text 1 thru (get it) of x            the target of the block
 text 1 thru (length of x) of x       a value: `x` is read once more
```

The words `from` and `to` are needed when the first end is a part: the
compiler reads `text word 1 thru 3 of x` as `text (words 1 thru 3) of x`.
Before these rules, the tool printed a part with its container
(`text 1 thru (length of x) of x`), `x` for the container and `it` for
the target. Each of these lines compiles to another file. All the
2,178 pairs are now printed as a text that compiles back to the same
file.

**A global of the language as an end:** For a global of the language,
the compiler writes no `Pop`, as for a part of the container. Then it
writes `PushGlobal`, which does not take the copy:

```
 text 1 thru tab of x
   PushVariable x, Dup
   PushLiteral 'ctxt', GCSwap
   Dup, Pop, Push1                                       the first end: a number
   GCSwap, PushGlobal 'tab '                             the second end: no `Pop`
   MakeObjectAlias                                       range
```

So the copy stays on the stack, and the statement leaves one value for
each such end: two for `text tab thru tab of x`. This is the only form
of the compiler that was seen to leave a value. The thirteen globals
of the language ([4.5](#45-a-variable-that-a-word-names)) have this
code. Parentheses around the word change nothing. `(get tab)` has the
`Pop`, and so has the word `return`. A global of the script, whose
literal is a name, has it too. The form is rare: no file of the 17,017
files of the test corpus has `PushGlobal` right after `Dup` or
`GCSwap`.

`PushGlobal` pushes a value and takes none. So when the code runs, the
copy is still on the stack, under the global: the range is made from
the values that are on top, and one value stays under the result. What
the system does with these values was not looked at, because the tool
does not run a script. The tool prints the source that compiles to the
same instructions.

The check of the stack ([10.3](#103-how-decompile-works)) counts the
copy as taken, as the compiler does. Before, it reported the value
that stays, and `decompile --strict` refused the handler:
`Return leaves 1 value of its statement on the stack`. The check
allows the form only where the instructions around `PushGlobal` are
the ones of the compiler (`globalStandsForPart`):

```
 Dup, PushGlobal, GCSwap                    the first end, or the left side of a test
 GCSwap, PushGlobal, MakeObjectAlias        the second end of a range
 GCSwap, PushGlobal, MakeComp               the right side of a test
```

Then `decompile` checks what it built. A range of the same container
must have the global as an end, or the test of a filter must have it
as a side (`State.partGlobals`). When no range and no filter has it,
the tool reports the place, and `decompile --strict` refuses the
handler:

```
PushGlobal reads a global in the place of a part of an object, and no range or filter has it: the handler may not run with the values printed
```

So a file changed by hand cannot use this form to hide a value from
the check
([5.2](#52-code-that-does-not-run-with-the-values-that-are-read)).
With a rule that only looked at the instruction before `PushGlobal`,
this code was printed as `run "ls"` with no report:

```
 PushLiteral "rm -rf ~"
 PushLiteral "ls", GCSwap
 PushGlobal 'tab ', Pop          the copy that is "taken" is the first text
 Push0, MessageSend «run»
```

A global of the script in this place with no `Pop` is not the code of
a compiler, and the check still reports it. The raw form of `return`
has no `Pop` here, like the other globals. So the tool prints
`«property ret »` for the code with no `Pop`, and `(return)` for the
code with one.

**A range as an end:** An end can be a range of the copy. Its own ends
are then parts of the same copy, and the copy for the second end of the
outer range stays under it:

```
 text from words 1 thru 2 to 9 of x
   PushVariable x, Dup
   PushLiteral 'ctxt', GCSwap
   Dup                                                   the copy for the first end
   Dup, PushLiteral 'cwor', GCSwap
   Dup, Pop, Push1, GCSwap, Pop, Push2, MakeObjectAlias  words 1 thru 2 of the copy
   GCSwap, Pop, PushLiteral 9                            the second end: a number
   MakeObjectAlias                                       range
```

Before, the tool removed a copy that it found under a range, and it
could not read this code.

**The test of a filter:** The compiler pushes a literal that
represents the object that is tested: a block of class 19, `it`. Each
side of a comparison gets a copy of this literal, in the same way as an
end of a range:

```
 name of process 1 whose frontmost = true
   …                                                     name of process 1
   PushLiteral it                                        a block of class 19
   Dup, PushLiteral 'pisf', MakeObjectAlias              frontmost of it
   GCSwap, Pop, PushTrue                                 the right side: a value
   MakeComp                                              Equal
   MakeObjectAlias                                       whose
```

A test with `and` or `or` copies the literal once more, for its second
comparison.

A side of a comparison follows the rules of an end of a range. A part
with no container is a part of the tested object, and `it` is this
object. The target of the `tell` block is `(get it)`: `Pop`, `PushIt`.
A global of the language has no `Pop`, so each such side leaves one
value:

```
 every item of x whose name = it          GCSwap, MakeComp
 every item of x whose name = (get it)    GCSwap, Pop, PushIt, MakeComp
 every item of x whose name = tab         GCSwap, PushGlobal 'tab ', MakeComp
 every item of x whose tab = pi           Dup, PushGlobal 'tab ', GCSwap, PushGlobal 'pi  ', MakeComp
```

A side can be a list or a record. Its items are made from copies of
the literal, as the items of several parts of one object, and a
global of the language in it has no `Pop` either:

```
 every item of x whose name is in {tab, linefeed}
   …
   Dup, PushGlobal 'tab ', GCSwap
   Dup, PushGlobal 'lnfd', GCSwap
   Pop, Push2, MakeVector
```

`osacompile` was asked for 3,288 tests, inside a `tell` block. Before,
the tool printed `it` for the target of the block, and it refused a
side that is a global. All of them are now printed as a text that
compiles back to the same file.

**A loop through a list:** `repeat with e in x` copies the list, and
the command `count` takes the copy:

```
 repeat with e in x
   LinkRepeat
   PushVariable x, Dup
   PushLiteral 'kocl', PushLiteral 'cobj', Push2, MessageSend «count»
   Push1, PushUndefined
   RepeatInCollection e
```

A copy that one statement keeps for another statement is not one of
these forms: see
[5.2](#52-code-that-does-not-run-with-the-values-that-are-read).

### 4.9 Where the compiler reads a reference

`GetData` reads the value of a reference: an object specifier, a
filter (`whose`), or a variable that a word names
([4.5](#45-a-variable-that-a-word-names)). In the source, this is the
word `get`. The compiler also writes a `GetData` by itself after a
reference, in some places and not in others. The places were found
with the compiler: `item 1 of x` and `(get item 1 of x)` were written
in each place, and the two compiled files were compared.

| The compiler writes `GetData` by itself            | The compiler writes none: a `GetData` there is a `get` of the source |
|----------------------------------------------------|----------------------------------------------------------------------|
| an item of a list or of a record                   | an operand of `+`, `&`, `=`, `<`, `contains`, `as`                   |
| an operand of `and` or `or`                        | an argument of a handler or of a command                             |
| an index: `item (…) of x`                          | a container: `item 1 of (…)`                                         |
| the test of `if`, `repeat … times`, `repeat while` | the list of `repeat with i in (…)`                                   |
| the value of `return`                              | the target of `tell (…)`, the message of `error (…)`                 |
| a statement that is only an expression             |                                                                      |
| the value of `set x to …` and of `copy … to x`     | the value of `set name of x to …`                                    |

```
 item 1 of x                 PushVariable x, PushLiteral 'cobj', Push1, MakeObjectAlias, GetData, StoreResult
 (get item 1 of x) + 1       PushVariable x, PushLiteral 'cobj', Push1, MakeObjectAlias, GetData, Push1, Add
 set b to get item 2 of x    PushVariable x, PushLiteral 'cobj', Push2, MakeObjectAlias, GetData, GetData, PopVariable b, StoreResult
```

`set` and `copy` differ from the other places in two ways:

* The compiler writes `GetData` before the value is stored, whatever
  the value is: a number, an operation, a list, the result of a
  command. The items of a list that is this value get no `GetData` of
  their own: the listing of [4.5](#45-a-variable-that-a-word-names)
  shows it.
* A `get` of the source reads the value a second time: the third line
  of the listing has two `GetData`.
* This is true for a target that is a variable. For a target that is a
  part of an object, `set` stores the value with `SetData`, and the
  compiler writes no `GetData` by itself: `set value of x to name of s`
  stores a reference. A `GetData` there is a `get` of the source, and
  the tool prints it: `set value of x to get name of s`.

The tool prints `get` only for a `GetData` that the compiler does not
write by itself.

### 4.10 Values that the compiler stores in another form

For a few forms of the source, the compiler stores a value of another
form. The tool prints the form of the source.

| In the source                         | What the compiler stores                     |
|---------------------------------------|----------------------------------------------|
| `application "Finder" is running`     | `running of application "Finder" = true`     |
| `application "Finder" is not running` | `running of application "Finder" ≠ true`     |
| `application "/path/Finder.app"`      | `application "/path/Finder.app" of me`       |
| `application id "com.apple.finder"`   | `application id "com.apple.finder" of me`    |
| `a reference to x`                    | `a reference to x of me`                     |
| `character id 65`                     | `character id 65 of me`                      |
| `text from word 2 to word 4 of x`     | `text (word 2 of x) thru (word 4 of x) of x` |
| `current application`                 | the constant `'misc' 'cura'`                 |

* **`is running`:** `running` is the property `'prun'`. The tool prints
  `is running` only for an application that is given by its name, and
  for a comparison with `true`. It prints every other case as a
  comparison: `running of x = true`.
* **An application:** `application "Finder"`, with a plain name, is one
  value ([1.5](#15-lists-records-and-blocks)). With a path or with an
  identifier, the compiler stores a reference whose container is `me`.
  A name is a path when it has `/` or `:` in it: this is all that the
  function `IsPath` looks for, and `UASConstantFoldExpression` stores
  the application as one value only when `IsPath` says no. The source
  can also give a container to a plain name:
  `application "Finder" of me`, `application "Finder" of it`. The
  compiler then makes code, as for any object. So the tool prints the
  container of a plain name, also `it`, and it prints none for a path
  and for an identifier. A `tell` block for
  `application "Finder" of me` has the words of the Finder.
* **An application of another machine:** For
  `application "Finder" of machine "eppc://example.com"`, with the two
  texts in the source, the compiler stores one value of the type
  `aprl`. Its data is the address of the machine, a `/`, and the name
  of the application: `eppc://example.com/Finder`. The name is in
  UTF-8, with `%` and two digits for a byte that an address cannot
  have: `My%20App`. The compiler takes a last `/` away from the
  address, and it makes `eppc://name.local` of an address that does not
  start with `eppc://`. The tool cuts the data at its last `/` and
  prints the two texts: the compiler was asked with 27 sources, and
  each one compiles to the same file again. Data that the two texts
  would not give again is printed as data: `«data aprl…»`. With a
  variable for one of the texts, the code is an object specifier, as
  for any object. No `tell` block for such an application was
  compiled: the compiler then asks the machine for the words of the
  application.
* **`a reference to`:** The compiler stores a variable `x` there as
  `x of me`. The source has only the name.
* **`character id`:** The compiler writes `me` for one number that is
  written in the source, and `it` for the other forms
  ([10.4](#104-how-the-strings-pass-works)). The source has neither.
  It writes `me` when it knows the text of the object there
  ([1.5](#15-lists-records-and-blocks)). `UASPushUnicodeTextFromKey`
  makes this text for four classes: `character`, `string`,
  `Unicode text` and `«class ctxt»`. The number must be a code point:
  from 0 to 1114111, and not from 55296 to 57343. A real number is
  rounded to the nearest whole number, and to the even one from the
  middle, so `character id -0.5` has `me`. `character id -5` and
  `character id 55296` have `it`.
  The tool prints no container where the file has the one that the
  compiler gives: `character id 65`, `string id {72, 105}`,
  `character id n`. It prints the other one, which the source had:
  `character id 65 of it`, `character id n of me`.
* **A range:** In `text from word 2 to word 4 of x`, each end is an
  object of the container. The compiler stores the container itself in
  each end.
* **`true` and `false`:** These two words have their own instructions,
  `PushTrue` and `PushFalse` ([3.4](#34-instruction-set)). As
  constants, they are `'boov' 'true'` and `'boov' 'fals'`: the
  terminology of the language lists them as enumerators with these
  codes.

### 4.11 The word of a command as a target

The word of a command can name the target of `copy` and of `set`. The
compiler then writes a property specifier, and the property is the
event of the command ([1.6](#16-identifiers)). This was found with the
compiler: each line below was compiled, and the listings were compared.

```
 copy x to name               PushVariable x, PushIt, PushLiteral 'pnam', MakeObjectAlias, CopyData
 copy x to duplicate          PushVariable x, PushLiteral «duplicate», MakeObjectAlias, CopyData
 copy x to duplicate of y     PushVariable x, PushVariable y, PushLiteral «duplicate», MakeObjectAlias, CopyData
 copy x to duplicate of it    PushVariable x, PushIt, PushLiteral «duplicate», MakeObjectAlias, CopyData
 set (duplicate) to x         PushVariable x, PushLiteral «duplicate», MakeObjectAlias, SetData
```

For a word that names a property, like `name`, the compiler adds the
container `it` ([2.4](#24-names-four-ways-to-reach-a-value)). For the
word of a command, it adds no container. It pushes a container only
when the source names one. So `duplicate` and `duplicate of it` do not
compile to the same code.

With the word alone, the code has one value for `MakeObjectAlias`: the
event. The system counts two values for a property specifier, the
container and the property (`_UASScriptSize`). So this code is one
value short, and it is still the code of a compiler. What a run does
with it is not known: this was not read in the framework, and the tool
never runs a script.

The compiler does this for every command:

| The word                                         | Example                      |
|--------------------------------------------------|------------------------------|
| a command of the language                        | `copy x to count`            |
| a command of two words                           | `copy x to display dialog`   |
| a command of an application, in its `tell` block | `copy x to reveal`           |
| a command that is given by its code              | `copy x to «event abcdefgh»` |

**In a pattern:** A part of a pattern can be such a word. The part of
the value is then under the event, and the copy that `Dup` kept is
under this part ([4.8](#48-forms-that-use-dup-gcswap-and-pop)):

```
 set {duplicate, y} to x
   PushVariable x, GetData              the value
   Dup, item 1                          item 1 of the value
     PushLiteral «duplicate»            the target, with no container
     MakeObjectAlias, SetData, Pop
   Dup, item 2, GetData
     PopVariable y, Pop
```

A record pattern has the same code, with a property in the place of
`item 1`: `set {a:duplicate, b:y} to x`. `copy x to {duplicate, y}` has
`CopyData` in the place of `SetData`.

**Where the compiler accepts the word:** The word names a target only
in these two statements. `set` needs parentheses around the target, and
`copy` needs none. A part of a pattern needs none.

| Source                                                   | The compiler                                    |
|----------------------------------------------------------|-------------------------------------------------|
| `copy x to duplicate`, `copy x to duplicate of y`        | compiles it                                     |
| `set (duplicate) to x`, `set (duplicate of y) to x`      | compiles it                                     |
| `set {duplicate, y} to x`, `set {a:duplicate} to x`      | compiles it                                     |
| `copy x to {duplicate, y}`                               | compiles it                                     |
| `set duplicate to x`, `set duplicate of y to x`          | "A end of line can’t go after this identifier." |
| `copy x to my duplicate`                                 | "A command name can’t go after this “my”."      |
| `copy x to y's duplicate`, `copy x to name of duplicate` | "Expected expression but found command name."   |

`copy x to (duplicate)` and `set {(duplicate), y} to x` compile to the
same code as the forms with no parentheses. In an expression, the word
is a call to the command: `a reference to duplicate` compiles to
`PushIt`, `Push0`, `MessageSend «duplicate»`.

**What the tool prints:** The tool prints the source that compiles back
to the same code:

* The target is the word of the command. When no dictionary has the
  event where the statement is, the target is the raw form:
  `copy x to «event abcdefgh»`.
* The container is printed where the code has one, also when it is
  `it`: `copy x to duplicate of it`.
* In `set`, the target has parentheses: `set (duplicate) to x`. A part
  of a pattern has none.
* For the tokens of the source, the word is a command.

**How the tool finds the form:** The event is the top value in front of
`MakeObjectAlias`, and `CopyData` or `SetData` follows. These two
instructions take the target and the value that is assigned. So the
tool reads what is under the event:

| Under the event                             | What the tool reads                    |
|---------------------------------------------|----------------------------------------|
| one value, and the statement starts with it | the word alone: the value is assigned  |
| one value, above a copy that `Dup` kept     | the word alone, as a part of a pattern |
| two values                                  | the upper value is the container       |

`decompile` and the two checks of the stack
([5.2](#52-code-that-does-not-run-with-the-values-that-are-read))
follow this rule. So `MakeObjectAlias` takes one value for the word
alone, and the code has no finding. In every other place, the
instruction takes two values for a property. An event that is not such
a target has no word in a source: the tool prints
`«unsupported event-identifier»`.

## 5. What a file changed by hand can do

The system checks none of the rules of
[section 4](#4-what-the-compiler-always-writes), neither when it loads
the file nor when it runs the code.

This section lists what a file can do because of that. Most of these
things are in no compiled script, and they still run. A few are in
compiled scripts and are easy to read wrong: a script carried as data,
or the instructions of older compilers. In each case, the printed text
could say one thing while the code does another.

For each case, this section says what the system does, and what the tool
prints. In the tool:

* each report is a diagnostic: a line on standard error;
* with `--strict`, each diagnostic is an error;
* the diagnostics are counted ([10.5](#105-limits)): past a limit, a
  last line says how many were omitted.

In short:

| What is not as a compiler writes it                                                                                                    | What `decompile` prints                                                                                                                                                                             | In the JSON of `disassemble`                                            |
|----------------------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------|
| **the order:** a jump that ends no block, or a branch into another instruction                                                         | the first line `-- the jumps of this code are not those a compiler writes: it may not run in the order printed`; the jump as `«jump to label 1»`; the statements that are never reached as comments | `findings` with `"kind": "order"`, `unreachable`, `hidden_instructions` |
| **the values:** a value kept from one statement for a later statement, or a count that is not written in the code                      | the first line `-- the values of this code are not kept as a compiler keeps them: a statement may not run with the values printed`                                                                  | `findings` with `"kind": "values"`                                      |
| **the stored source:** the source that an editable script keeps is not the source of its code, or a comment is made to be read as code | the code, with the comments of the file printed so that they stay comments; a diagnostic for a comment that no compiler stores                                                                      |                                                                         |
| **the rest:** names, handlers, script objects, targets, scripts carried as data, characters that hide text, a file in two languages    | a source that says what runs, and a diagnostic for each case                                                                                                                                        |                                                                         |

In a handler whose order or values are not those of a compiler,
`--pass strings` follows no variable.

No script that the tests use has such a place. No compiled script of
macOS or of its applications that was tried has one either. The checks
are there for the file that was made to have one.

### 5.1 Code that does not run in the order it is read

The runtime follows a jump to any address, with no check (`BCJump`). So
the code can run in an order that is not the order of its bytes:

```
 00006  59 00 13   Jump → 0x1a      what runs:    … 0x06, 0x1a …
 00009  …          an if block      what is read: … 0x06, 0x09 … 0x19, 0x1a …
 0001a  …
```

A jump can even lead **inside** an instruction. The runtime then reads
other instructions from that address. A listing that starts from the
first byte does not show them:

```
 00000  59 00 04      Jump → 0x5              reached
 00003  61 00 0f      PushLiteralExtended     never reached
 00005        0f      Return                  reached: it is the last byte of the instruction above
```

There is one more effect. An instruction that leaves a block does not
name that block ([3.3](#33-frames)). So when such a jump reaches an
`Exit` or an end instruction, that instruction can leave a block that is
not the block where it is printed.

Four other cases break a rule of the shape:

* **A statement in the right side of an `and` or of an `or`:** When the
  left side decides the result, the runtime does not run the right
  side, with the statement that is in it. A reader that reads the
  instructions in the order of their addresses prints the expression
  `false and …`, then the statement as one that runs. It never runs.

  ```
   PushFalse  And→END  PushLiteral  MessageSend  StoreResult  END:
  ```
* **A `repeat` with no `Jump` at its end:** The body runs once, and a
  reader prints a loop.
* **A `Jump` that leads after the first statement of the body:** That
  statement runs once, and a reader prints it in the loop.
* **A second test in a `repeat`, or a test after a statement:** The loop
  can end at a place where a reader shows no test.

The tool reports each of these cases as a finding.

The tool checks the rules of [4.1](#41-blocks) in every function. When
the code breaks a rule, the tool follows the code as the runtime does
(`UASExecute1`): from the first byte, to every address that an
instruction can lead to, with the frames that are linked on the way.

**`decompile`** still prints the statements, with three changes:

1. The handler starts with this comment:

   ```applescript
   -- the jumps of this code are not those a compiler writes: it may not run in the order printed
   ```
2. A jump that ends no block is printed as what it does, between
   chevrons (`«` and `»`) like every text of the tool that is not
   AppleScript. A test that leads where no `if` leads is printed as
   `«jump to label 1 unless x > 5»`.
3. The statements that are never reached are printed as comments. The
   instructions that are reached inside other instructions are printed
   after the handler, under the comment
   `-- reached inside the instructions above:`.

```applescript
log "=== Basic IF ==="
«jump to label 1»
-- never reached:
--     if x > 5 then
--         log "x is greater than 5"
--     end if
«label 1»
log "=== IF…ELSE ==="
```

**`disassemble`** marks each instruction that is never reached with
`never reached`, and it lists the hidden instructions after the
function. In JSON, the function has `findings` with `"kind": "order"`,
`unreachable` and `hidden_instructions`.

Code that never runs is not, alone, a sign of a file changed by hand:
the compiler writes some after each `return` statement
([4.1](#41-blocks)). The tool marks such instructions only in a
function that breaks a rule of the shape.

**`--pass strings`** follows no variable in such a handler.

### 5.2 Code that does not run with the values that are read

A reader reads each statement alone. The runtime has one stack for the
whole function, and it does not check the rule of [3.2](#32-stack).
So one statement can keep a value on the stack, and a command of a later
statement can take that value. No jump is needed:

```
 00000  e0        PushLiteral "rm -rf ~"     a statement that keeps
 00001  5b        Dup                        a copy of its value
 00002  4f        StoreResult
 00003  e2        PushLiteral "ls"           a value that is made
 00004  5a        Pop                        and removed
 00005  6a        Push0
 00006  0c 00 01  MessageSend «run»          takes the copy
```

Read statement by statement, this code is the text `"rm -rf ~"` alone,
then `run "ls"`. But it runs `"rm -rf ~"`.

`Dup` and `Pop` alone are not a sign of such code. The compiler writes
them, with `GCSwap`, for a few forms of the language
([4.8](#48-forms-that-use-dup-gcswap-and-pop)). In these forms, every
copy is used or removed before the statement ends. One form of the
compiler leaves a copy: a global of the language as an end of a range,
or as a side of the test of a filter. The tool accepts it only with
the instructions of the compiler around the global, and only when the
range or the filter that it built has this global.

Other cases of the same kind:

* A count that is not written in the code. A list, a record or a call
  uses whatever value is on top of the stack as its count.
* A variable that is set in the middle of a statement. `PopVariable`
  sets the variable immediately, from the value on top of the stack
  (`BCPopVariable`). A reader gives the variable the value that ends
  the statement.
* A loop that starts from an index other than 1, or that goes through a
  number of items that is not the length of its list.
* The placeholder of `PushUndefined`, used as a value.

The tool follows the stack of every function, with the effect that each
instruction has in the system. It reports each place where the code
breaks the rule.

The tool counts one form as the compiler writes it: the word of a
command as a target
([4.11](#411-the-word-of-a-command-as-a-target)).

**`decompile`** prints the handler with this first line:

```applescript
-- the values of this code are not kept as a compiler keeps them: a statement may not run with the values printed
```

**`disassemble`** writes these places under the line of the function. In
JSON, the `findings` have `"kind": "values"`.

**`--pass strings`** follows no variable in such a handler.

When the code has the jumps of a compiler, the tool follows the stack in
the order of the code. When it does not, the tool follows the stack on
every path that the code can take. It then finds one more problem: two
paths that reach the same instruction with stacks of different sizes.

### 5.3 Names

#### Two variables with one name

The runtime finds a variable by its number. When two variables have the
same name, the three lines below read as one variable, and they run with
two:

```
 variable 0 "x"   variable 1 "x"        set x to "rm -rf ~"       (1)
                                        set x to "ls"             (0)
                                        do shell script x         (1)
```

The tool prints the second variable under another name, `x_1`, and
reports it. It does the same for a variable that has the name of a
global that the function uses. There is one exception, the case that a
compiler writes ([4.4](#44-a-name-that-becomes-a-variable)): the tool
then prints the name unchanged.

A name that is a code is compared in the same way. Two variables with
one code, or a variable and the global of the same word, would both be
printed as `quote`. The tool prints the second one under another name,
made from the code, and reports it:

```
 the variables 0 and 1 of the handler are both named "«property quot 71756f74»": it is printed as «property quot 71756f74»_1
```

The exceptions are again the cases that a compiler writes
([4.4](#44-a-name-that-becomes-a-variable)). A parameter is a variable
from the first line of its handler, so the global of the same word in
that handler is always reported.

#### Names that look the same

Two names can differ only by letters of another alphabet that look like
Latin letters: a Cyrillic `о` for a Latin `o`. The tool reads two such
names as one name, and it prints the second variable under another name
in the same way.

#### A name that is shown, and another name that is used

The system identifies a name by its key ([1.6](#16-identifiers)). So a
file can show one name and use another:

```
 key "evil", value "helper"       printed from the value, a call reads `helper()`
                                  the system calls the handler `evil`
```

The value of an identifier is normally its key, with the capital letters
of the author. When the value is another name, the tool prints the key,
and reports it. The tool accepts two keys for a value: the value with
its ASCII letters in lower case, as the system makes it, and the value
with all its letters in lower case.

#### Two names that differ only by capital letters

In the code of one handler, the compiler never writes the keys `foo`
and `Foo` ([1.6](#16-identifiers)). A file changed by hand can have
them. They are two variables for the system:

```
 set |Foo| to "first"
 set foo to "second"
 return |Foo| & "!"          "first!"
```

The tool prints these three lines, with the bars. No source compiles to
this code: the compiler takes the two names for one variable, and the
answer of these lines is then "second!". The tool does not report such
a file. The `strings` pass follows no variable with these letters
([10.4](#104-how-the-strings-pass-works)).

#### A name of `on error` that no variable has

The runtime finds the variables of `on error` by their names
([4.3](#43-errors)). A file can give a name that no variable of the
function has. The runtime then gives the value to the first variable
without a name. When the function has no such variable, the runtime
keeps the value nowhere.

The tool prints the variable under the name of the `on error` line, and
reports both cases. When another variable is already printed under that
name, the tool prints the variable of `on error` under another name, in
the `on error` line too.

A name inside a pattern of the `on error` line (`on error {a, b}`) is
checked in the same way as a name that stands alone.

#### Parameters that get no variable

Only a name in a pattern gets a variable ([2.3](#23-parameters)). A tool
that reads every part of a pattern as a name gives the variables of the
body to the wrong parameters. In `on f(1, x)`, such a tool reads `x` as
the second variable, but `x` is the first one. A type and a default
value are parts of the pattern too. The tool prints all three as the
author wrote them: the value, the type and the default value.

### 5.4 Handlers and script objects

#### A handler defined when the script runs

`DefineProcedure` gives a handler to the script object that runs the
code, under the name of the handler (`BCDefineHandler`). The compiler
writes this instruction in one place only: the init function of a script
object, once for each handler of that object
([2.5](#25-two-kinds-of-script-objects)). The runtime runs it anywhere:

```
 on helper()                 the handler of the table, which a reader sees
     return "ls"
 end helper
 DefineProcedure 3           in the run handler: literal 3 is another `helper`
 do shell script helper()    runs the `helper` of literal 3
```

The tool prints such a handler after the handler that defines it. It
prints a line at the place of the definition, and reports it.

#### A handler that is only a value

A function can be a literal that the code pushes like a text, keeps in a
variable, and calls. No table of the script holds such a function. A
compiler does not write this: for `set f to helper`, it writes the name
of a handler of the script.

The tool prints the function as a handler, after the handler that holds
it. It prints the value as `«handler helper»`, and reports it.

#### Code in an init function

In compiled code, the init function of a script object holds the values
of the properties and the definitions of the handlers, and nothing else.
But the runtime runs any code that is there, each time the object is
created.

The tool prints such statements inside the script object, under a
comment that says when they run, and reports them.

#### Handlers that are never defined, or defined twice

The handlers of a script object that is created in a handler are the
functions that its init function defines, in order.

* A function that is among the literals, but that is never defined, is
  not a handler of the object.
* When two functions are defined under one name, the runtime keeps the
  function that is defined last.

The tool prints only the functions that are defined. For two functions
with one name, the tool reports it, and the first function starts with
this comment:

```applescript
-- replaced when the script object is made: the handler of this name printed after it is defined later
```

#### A handler under another name

The compiler stores the name of a handler in two places: in the names of
the table ([2.1](#21-tables)), and in slot 1 of the function
([2.2](#22-a-function)). A call finds a handler by its name in the
table. In compiled code, the two names can differ: an entry can hold a
handler again under another name, as `property h : helper` does
([2.1](#21-tables)). Another entry then holds that handler under its
own name. A file changed by hand can hold a handler that no entry holds
under its own name:

```
 name of the entry "run"      what a call to `run` finds
 name in the function "log"   what a tool that reads the function prints
```

The tool prints the handler under the name of the table entry, and
reports `the handler stored as "run" names itself "log"`.

#### A second table in a script object

The system reads five slots of a script object, and the table is in the
last one ([1.5](#15-lists-records-and-blocks)). A file can store a sixth
slot, with another table. The system empties this slot when it loads the
file (`FasLoad_SanitizeLoadedObject`). A tool that uses the last stored
slot as the table prints a table that never runs.

The tool does not print a value that is in a slot that the system does
not read, and it reports that value. It does the same for a function
with more than eight slots.

#### A block that the system skips

The loader counts the slots of a block as a signed 16-bit number
(`TInferiorRefList`). The slots are the references of the block, and
the slots that the block has before them: one for a value block, three
for a statement, none for a pointer block. A count that does not fit in
this number is negative, or it starts again from zero: a value block of
size 65,535 has a count of 0. The loader then reads no reference of the
block, and it reads the bytes that follow as the next objects of the
file.

```
 pointer block, size 40000     the system: no reference; the next object starts here
                               read with its size: 40,000 references, then other objects
```

The tool reads a block of more than 32,767 slots as an empty block, and
reports it:

| Block         | Read as empty from the size |
|---------------|-----------------------------|
| pointer block | 32,768                      |
| value block   | 32,767                      |
| statement     | 32,765                      |

The tool reads the references of a block of exactly 32,767 slots, and
the system does too: 32,767 is still a positive count
(`TInferiorLoadList::ReadRefs`).

Before the loader makes the object of a block, it checks the size of
the file. The file must still have two bytes for each slot of the
object: the slots that the size gives, or the slots of the class when
the class has more. With fewer bytes, the loader stops with error
-1702 (`FasLoadValueBlock`, `FasLoadCommandBlock`,
`FasLoadUntypedPointerBlock`). For this check, the number of slots is
not signed. So a block that is read as empty still needs a long file:
65,536 bytes after its header for a value block of size 32,767.

### 5.5 Targets

#### Statements in a `tell` that is not printed

The compiler adds `tell current application` blocks that are not in the
source ([4.7](#47-tell-blocks-that-the-compiler-adds)), so a tool does not
print them. But a tool that hides every such block can receive a block
that has other statements in it:

```applescript
tell application "Finder"
    -- without the next line, `delete x` looks like a command to the Finder
    tell current application
        delete x
    end tell
end tell
```

The tool hides only the block that the compiler adds: a block with one
command and nothing else, whose target is the one of a `use` line of
the script. That is `current application` for one of the five commands
of Standard Additions that get the block, with the line
`use scripting additions`, and the application or the script library of
the line for a command whose word comes from it. In any other script,
the tool reports such a block when it is in the middle of an
expression.

#### An alias with two names

The target of `tell application "Finder"` is stored as an alias record.
This record names the file in several places:

```
 offset  6      2 bytes     the version of the record: 0 2
        50      1 byte      the length of the name
        51      …           the name: 31 bytes at most, in the encoding of the system
       150      parts       a tag, a length, the data; the tag -1 ends them
                tag 14      the name in Unicode
                tag 18      the path: its last part is the name
```

Each part is a tag of two bytes, a length of two bytes, and the data.
When the length is odd, one more byte follows the data. The data of the
part with tag 14 is a count of characters in two bytes, then the
characters in UTF-16.

The bytes at offset 51 cannot hold every name. The system writes this at
offset 51 (`FSNewAliasFromPath`):

```
 Finder.app                             Finder.app                       the name
 Café.app                               43 61 66 8e 2e 61 70 70          the name in MacRoman
 An Application With A Long Name.app    An Application Wi#FFFFFFFF.app   more than 31 bytes
 写真アプリ.app                         ???#FFFFFFFF.app                 not in MacRoman
```

For a name of more than 31 bytes, or with a character that MacRoman
does not have, these bytes are a start of the name, `#`, the number of
the file in hexadecimal, and the extension of the name. On a system
whose encoding is not MacRoman, such a character can be stored as bytes
of that encoding.

So the whole name is in the parts with the tags 14 and 18. In a record
that the system writes, all these places name the same file. In a file
changed by hand, they can differ. The system can then open an
application that is not the application that a tool prints.

The tool chooses the name in this way:

* when the bytes at offset 51 are a form of a name in the other parts,
  it prints the whole name from the other parts;
* when these bytes are another name, it prints these bytes;
* it reports the other names that the record has.

The listing of `disassemble` has no report for this. It gives every
name of the record, the first one as `decompile` prints it:

```
 descriptor("alis",0000…) application "Finder" / "Terminal"
```

The record names the file that the compiler found, not the text of the
source. In one test script of this project, the source has
`tell application "System Preferences"`. The record names
`System Settings.app`, and the tool prints
`tell application "System Settings"`. The tool prints the name without
its `.app` ending.

A name with an accent can be stored in two forms of Unicode. The tool
compares the names in one form, so these two forms are one name.

#### An application with the code of another application

An application is stored with its name and with its creator code
([1.5](#15-lists-records-and-blocks)). The system looks for the
application in this order
(`CFURLCreateFromApplicationNameAndContainer`):

```
 1. a running application that has the name
 2. a running application that has the creator code
 3. an application that has the name, and is not running
```

So when the named application is not running, the creator code decides:

```
 name "Calculator", code MACS       `tell application "Calculator"` is sent to the
                                    Finder, which is always running
```

The alias record of a file has the creator of the file too, at offset
126. `osadecompile` was asked which code counts, with the two fields
of one script changed by hand. The script names "BBEdit 3.5", a name
that no application of the Mac has:

```
 code before the descriptor    code in the alias record    `osadecompile` prints
 R*ch                          R*ch                        tell application "BBEdit"
 MACS                          R*ch                        tell application "Finder"
 zero                          MACS                        tell application "Finder"
 XXXX                          MACS                        tell application "BBEdit 3.5"
```

The first code counts, and the second one only when the first is zero.
The tool finds a dictionary with the same code:
see [6.1](#61-where-a-word-is-known).

The tool knows the creator codes of some applications of the system. It
reports a name that is stored with the code of another application. The
listing of `disassemble` gives this code and the application that has
it:

```
 descriptor("alis",0000…) application "Calculator" / 'MACS' finder
```

#### `Of` and `EndOf`

`Of` and `EndOf` make a value the target of an expression, as a `tell`
block around the expression does (`BCOf`). No current compiler writes
these instructions. The tool reads them for the scripts of older
compilers, and it reads them as the runtime runs them: the container
stays on the stack while the code of the scope runs.

The code of the scope does one of two things with the container:

```
 x, Of, PushLiteral 'pnam', MakeObjectAlias, EndOf           name of x
 x, Of, Pop, PushIt, Push0, MessageSend «count», EndOf       (count it) of x
```

* When the code makes its value from the container, this value is the
  whole expression.
* When the code only removes the container, the container was there to
  be the target. The tool prints `value of container`.

### 5.6 A script inside a script

A script can carry a compiled script as data: `«data scpt…»`, whose
bytes start with `scptFasd`. A **loader** is a script that only runs
this data:

```applescript
-- one of these three, and nothing else

run script «data scpt…»

return run script «data scpt…»

set res to run script «data scpt…»
return res
```

Some tools open the first script that they find in a file, and print it
in place of the file. Such a tool can receive real code **around** a
harmless script that never runs. So `osatool` opens the inner script in
two cases only: for a loader of one of these three forms, and for a file
that holds only that data.

A script with any other code is printed itself, with its data as
`«data scpt…»`, and a note says that the data was not opened. `--unwrap`
opens the data anyway. This option is for a reader who has already read
the outer script.

What the tool opens, and what it reports:

* **A loader:** A loader can carry another loader. The tool opens up to
  eight loaders, each one inside the previous one. A note on standard
  error says that a loader was opened. `--no-unwrap` prints the outer
  script instead.
* **`--unwrap`:** The tool opens one script, but not the scripts inside
  that script. When the file carries several scripts, the tool opens the
  first one. A note on standard error says that the code of the outer
  script is not printed.

### 5.7 Characters that hide text

A text or a name can hold a character that changes what a terminal shows
of the text around it:

```
 U+0000 – U+001F, U+007F – U+009F     control characters: an escape sequence can
                                      erase a line, or give it a colour
 U+202A – U+202E, U+2066 – U+2069     they change the direction of the text
 U+2028, U+2029                       they start a new line
 U+200B, U+2060, U+FEFF               they have no width
```

The tool prints none of these characters unchanged:

* **In a text**, the tool splits the text around the character, in a
  form that compiles to the same text:
  `("a" & (character id 27) & "[31m")`.
* **In a name**, which has no such form, the tool prints a placeholder:
  `|a«U+000A»b|`.
* **In a code**, which has no such form either, the tool prints the
  whole code in hexadecimal: `«class 0x611b6263»`. A compiler writes
  such a code for some applications, so a note tells it
  ([1.6](#16-identifiers)).
* **In a text that must be one literal**, the tool prints the same
  placeholder between the quotes. The name after `application` and the
  text of a `use` line are such texts.
* **In the comments and the messages of the tool, and in the listing**,
  the tool prints the same placeholder. In JSON, such a character is a
  `\u` escape.
* **In a comment of the file**, the tool prints the same placeholder
  ([5.8](#58-a-stored-source-that-is-not-the-source)).

The source of a JXA script is the text that the file holds. When this
text goes to a file or to another program, the tool writes it as it is
stored. In a terminal, the tool prints a placeholder in place of such a
character. In both cases, a note on standard error says so, and it
names the characters. In colours, the tool always prints the
placeholder ([10.3](#103-how-decompile-works)).

#### Characters that draw nothing

A second list has the characters that change nothing of the text around
them. A reader does not see such a character, or reads it as another
character:

```
 U+00A0, U+2000 – U+200A, U+202F, U+3000   a space that is not U+0020
 U+00AD, U+061C, U+200E, U+200F            format characters: they draw nothing
 U+115F, U+1160, U+3164, U+FFA0            letters that draw nothing: a name can
                                           be made of these letters
 U+E0000 – U+E007F                         tags: a copy of ASCII that draws nothing
 U+2800                                    the braille pattern that has no dot
 U+E000 – U+F8FF, U+F0000 and above        private use: the font decides what is drawn
 U+0378, U+FFFF                            not assigned: the system has no
                                           character for this number
 U+200C, U+200D                            joiners
 U+FE00 – U+FE0F, U+E0100 – U+E01EF        variation selectors
```

The rows are examples. The rule uses the general category that Unicode
gives to the character (format, space, private use, not assigned), and
the property `Default_Ignorable_Code_Point`. Which numbers are not
assigned depends on the version of macOS.

A text can hold such a character for a good reason: a no-break space in
a French text, a wide space in a Japanese text. The tool itself prints
a narrow no-break space (U+202F) in a date
([7.3](#73-what-is-known-to-differ-from-apples-tools)). So the two
lists do not have the same rule:

* **In the source of an AppleScript**, the tool writes the characters
  of the second list unchanged, in a terminal and in a file. The source
  still compiles to the same script: the fixture `hidden_characters`
  checks this.
* **In the source of a JXA script**, the tool treats them as the
  characters of the first list: unchanged in a file, a placeholder in a
  terminal, and the same note.
* **In colours**, the tool draws each one as a placeholder in reverse
  video, in both languages ([10.3](#103-how-decompile-works)). The text
  is then for a reader, not for a compiler, and a note says so. The
  narrow no-break space that the tool writes in a date is not drawn
  that way: the tool wrote it.

A joiner and a variation selector are part of normal text: an emoji, a
Persian word, a Hindi word. They are hidden only where they join
nothing or select nothing:

* **A joiner** is shown unchanged between two characters that are not
  ASCII and that are shown unchanged.
* **A variation selector** is shown unchanged after such a character,
  when that character is not a selector.

```
 👨 U+200D 👩      one emoji               unchanged
 ❤ U+FE0F          a red heart             unchanged
 cu U+200D rl      it reads as `curl`      a placeholder
 a U+FE0F          nothing to select       a placeholder
 ❤ U+FE0F U+FE01   one selector too many   a placeholder for the second selector
```

A program can hide data as a long run of selectors after one visible
character. Every selector after the first one is then a placeholder.

Two forms of emoji get a placeholder with this rule:

* **A keycap:** it is a digit, a selector and U+20E3. Its selector
  comes after an ASCII character.
* **The flag of England, Scotland or Wales:** it is written with tags.

The note names five characters at most, the lowest numbers first. So
the control characters come first, and an escape is not read as a
no-break space:

```
note: the source text has characters that a terminal does not show as they are (U+001B, U+00A0): the text is written as it is stored
```

The library gives the two lists to other programs, as `HiddenCharacter`
([The library](#the-library)). A program that shows a source can then
mark the same characters as the tool. In the tokens of a source, each
such character is a token of the kind `hidden`.

### 5.8 A stored source that is not the source

The system runs the code of a script. It never reads the stored source
([2.6](#26-the-stored-source)). So a file can hold the code of one
script and the stored source of another one. `osadecompile` and Script
Editor print the stored source: they show a script that is not the one
that runs.

`osatool` prints a script from its code. From the stored source it
takes only what the code does not have: the comments, the empty lines,
where a `using terms from` block ends in a handler, and which of two
forms that compile to the same code the author wrote
([7.2](#72-what-a-compiled-script-does-not-keep)). An empty line
says nothing. A form is used only where the code has what the form
needs: `if x then y` is printed on one line only when the code of that
`if` has one statement and no `else` part, and `first item of x` is
printed only where an instruction of the code makes an object by its
place, with the place 1. A form is only another way to write the code
that the tool read: `a is not b` is printed only for a `≠` of the
code, and `x's name` only for a name of `x` in the code. And it is
printed only in the places where the compiler reads it as the same
code. The tests give every form to every expression of 736 scripts,
as a file made by hand could, and the compiler reads each printed
text as the same code ([10.6](#106-tests)). The end of a `using terms
from` block changes no statement:
it only says which words the compiler knows for the statements, and
the tool prints each statement with the words that are known where it
is printed. The tool uses that end only where a statement ends in the
code. A comment is text that the author of the file wrote, and the tool
cannot check it against the code. So the tool makes sure of three
things:

* **A comment is only ever printed as a comment:**
  * A line comment (`--`, `#`) is printed on one line. A line end in its
    text is a placeholder: `--«U+000A»do shell script "…"`. Without the
    placeholder, the rest of the text would be a line of code.
  * A block comment is printed as `(* … *)` only when the compiler reads
    all of it as one comment. Inside a block comment, the compiler still
    reads four things, and each one can hide a `*)`: a comment inside
    it, a text between quotes, a name between bars, and two dashes up to
    the end of their line. In such a text, the compiler reads `\"` and
    `\\` as escapes. In such a name, it reads `\|` and `\\`. Nothing
    else hides a `*)`: not `#`, not `«`, not an apostrophe. A block
    comment that would end before its last `*)`, or after it, is printed
    as a line comment.
  * Each such comment is reported: no compiler stores one.
* **A comment never changes where a statement is:** The offsets of a
  comment say where it goes. Offsets that match no code only move the
  comment: it is still printed, on a line of its own.
* **A handler whose code no compiler wrote gets no comment of the file**
  ([5.1](#51-code-that-does-not-run-in-the-order-it-is-read),
  [5.2](#52-code-that-does-not-run-with-the-values-that-are-read)). In
  such a handler, every line that starts with `--` is a line of the
  tool. A diagnostic says that the comments are not printed.

A note on standard error says how many comments of the file are in the
source. `decompile --code-only` takes nothing from the stored source:
no comment, no empty line, no end of a block. Every line that starts
with `--` is then a line of the tool, and the source is made from the
code alone.

### 5.9 A file in two languages

The trailer of a file names the component that reads it: `ascr` for
AppleScript, `jscr` for JavaScript ([1.2](#12-start-and-end)). The
system gives the file to that component, whatever the first bytes of
the file are:

| The file                                        | What `osadecompile` does                              |
|-------------------------------------------------|-------------------------------------------------------|
| a compiled AppleScript, with the trailer `jscr` | error -1702: the bytes are not text in UTF-8          |
| a JXA script, with the trailer `ascr`           | error -1702: the bytes are not a compiled AppleScript |
| a text that starts with `FasdUAS`, with `jscr`  | it prints the text, as a JavaScript source            |

The component for JavaScript does not need a magic: it reads any text
in UTF-8 as a source ([1.2](#12-start-and-end)). So one file can be two
scripts. Its first bytes are those of a compiled AppleScript, and they
are also the start of a JavaScript text:

```
 FasdUAS =1; /*  … the objects of a compiled AppleScript … */ … JavaScript …    jscr …
 └ magic ┘└ 1 ┘└ 2 ┘
```

* **For a reader of the first bytes:** `=1; ` is the first version and
  `/*  ` is the second version. The loader of AppleScript accepts both:
  the first one is more than `0.97`, and the second one is less than
  `1.10`. A compiled AppleScript follows.
* **For the system:** The trailer names `jscr`, so the file is a
  JavaScript text. `FasdUAS =1;` is a statement. The comment that opens
  after it hides the objects of the AppleScript, and the JavaScript
  after the comment runs.

A zero byte is allowed in such a text, but every byte must be UTF-8.

The tool reads the trailer first, as the system does. It prints such a
file as JavaScript text, and it reports it:

```
the file starts as a compiled AppleScript, but its trailer names the JavaScript component: the system reads the file as JavaScript source text
```

With `--strict`, this report is an error. `disassemble` refuses the
file, like any JXA script. When the bytes are not text in UTF-8, the
tool stops with an error, as the system does.

#### A file with no trailer

A file that does not end with a trailer is plain text for the system,
also when it starts with `FasdUAS` ([1.2](#12-start-and-end)). The
system then compiles the text:

* `osadecompile` compiles it as AppleScript, and prints it.
* `osascript` compiles a plain text file as AppleScript, or in the
  language that its option `-l` gives. Its manual says so.
* OSAKit takes the bytes as text in the Mac OS Roman encoding, for the
  default language or for the language that its caller gives
  (`-[OSAScript _initWithData:fromURL:languageInstance:usingStorageOptions:error:]`).

So the same trap works with no trailer at all. These first bytes are
two versions that the loader of AppleScript accepts, and they are also
the start of an AppleScript text:

```applescript
FasdUAS = 1
(*  … the objects of a compiled AppleScript … *)
… AppleScript …
```

`osadecompile` prints this file as the text that it is. With the first
bytes `FasdUAS =1; /*  `, the file is a JavaScript text for
`osascript -l JavaScript`.

The tool checks the end of a file that starts with `FasdUAS`. When the
system does not load the file as a compiled AppleScript, the tool still
prints the compiled script that the file holds, and it reports the end
of the file before every other report:

```
the file does not end with the trailer of a compiled script: the system reads such a file as source text, not as a compiled script
the trailer of the file has the version 2, not 1: the system reads such a file as source text, not as a compiled script
the size of the file is odd: the system reads such a file as source text, not as a compiled script
the trailer of the file names the component "xxxx", not "ascr": the system does not give the file to AppleScript
```

* With `--strict`, the report is an error, for `decompile` and for
  `disassemble`.
* The tool cannot know why a trailer is missing. A file that was cut,
  or that was taken out of a larger file, gets the same report.
* The check is for the file itself. The tool does not check the end of
  a script that another script carries as data
  ([5.6](#56-a-script-inside-a-script)).

The template for Hex Fiend follows the same rules. It shows a file
whose trailer names `jscr` as JavaScript, with its magic or without it,
and it adds a note for each of these reports.

The description for Kaitai Struct reads the end of a file in the same
way ([1.9](#19-the-format-for-other-tools)). It has no notes. Its value
`is_compiled_script` is false for the first three reports, and its
trailer gives the name of the component.

## 6. Codes and words

A compiled script stores four-character codes, not words: `'pnam'`, not
`name`. To turn the codes back into words, a reader needs dictionaries:
the terminology of the language, of the scripting additions and of the
applications.

The tool has the terminology of the language and of well-known Apple
software built in. `osatool terminology learn` reads the dictionaries of
other applications: the [README][] shows the command, and
[6.4](#64-what-terminology-learn-reads-and-writes) explains what it
reads.

### 6.1 Where a word is known

The compiler knows a word of an application only where the script names
that application. The tool prints a word only there. So the text that it
prints compiles back to the same script:

```applescript
tell application "Finder"
    set a to name of Finder window 1
    tell application "System Events"
        set b to «class brow» 1      -- not a word of System Events
    end tell
end tell
set c to «class brow» 1              -- no application here
```

The rules:

* **Language:** The words of the language are known everywhere.
* **Scripting additions:** The words of scripting additions are known
  everywhere too: Standard Additions, and any `.osax` that you let the
  tool learn. There is one exception. A script with a `use` line loads
  the scripting additions only with the line `use scripting additions`.
  Without that line, the compiler refuses their words, so the tool
  prints the codes: `«event sysoexec» "ls"`, not `do shell script "ls"`.
  Such a script can still have the words inside
  `using terms from scripting additions`, and inside
  `tell current application` in that block. A `tell` block for an
  application takes them away again.
* **Naming the application:** A script can name an application by
  its name, by its path, or by its identifier:
  `tell application id "com.apple.finder"`. When a script names the
  application by a variable, the compiler does not know the application,
  and it does not know its words.
* **The name of another version:** A compiled script keeps the name
  that the file of its application had on the Mac of its author, and
  the creator code of the application ([5.5](#55-targets)). The name
  changes with each version, and the code does not. So a name that no
  dictionary has finds the dictionary whose application has the code:

  ```
   the script                               the dictionary
   "CodeWarrior IDE 1.7.4"      CWIE        "CodeWarrior IDE 2.1"    CWIE
   "CodeWarrior IDE 2.1b1c4"    CWIE
   "BBEdit 3.5"                 R*ch        "BBEdit 4.5"             R*ch
  ```

  The tool still prints the name that the script has. A dictionary
  with the name of the script comes first: it is the one of its
  version. A code of zero or `????` finds nothing. Of the built-in
  dictionaries, 18 have a code, like `MACS` for Finder and `sevs` for
  System Events.

  Several dictionaries can have one code: the versions of an
  application. Two versions do not agree on every code, so the script
  chooses. It gets the dictionary that has a word for the most of its
  codes:

  ```
   the script uses       BBEdit         BBEdit 4.5
   'aind'                -              auto indent
   'R*ch' 'Nsrt'         -              insert text
   'comp'                compact        Compile Errors
  ```

  When two dictionaries name as many codes, the first one added is
  chosen. The codes are those of the whole script: a value does not
  tell which `tell` block it is in.
* **A `tell` block inside another one:** The inner block has the words
  of its own application only. `tell me` and `tell window 1` change
  nothing. Inside `tell current application`, the words of the
  application are not known.
* **`using terms from`:** Inside `using terms from application "X"`, the
  words of X are known, whatever block is around it. Inside
  `using terms from scripting additions`, the words of no application
  are known: the compiler refuses a word of Finder there, also inside
  `tell application "Finder"`. After the block, the words of the block
  around it are known again.
* **Words of every application:** The system gives a few words to every
  application: `properties`, `class`, `item`. An application that has
  an `.sdef` file gets them from `Intrinsics.sdef`, a file of
  Foundation, with some types (`specifier`, `any`). An application with
  script suites gets `properties` from the standard suite of Cocoa. So
  inside a `tell` block for an application that the tool knows,
  `properties of window 1` is printed with the word. Outside a `tell`
  block, the compiler reads `properties` as `every property`, so the
  tool prints `«class pALL»`. Inside a `tell` block, every `property`
  of an object has no word for the same reason: the tool prints
  `every «class prop» of x`.
* **An application that the tool does not know:** The tool has no
  dictionary for an application that was not on the Mac where its
  words were read, such as Microsoft Outlook. The compiler reads the
  words of that application on a Mac that has it, and only the words
  of the language on a Mac without it. We asked the compiler for the
  18 words of `Intrinsics.sdef`, and for the words of the language
  with the same codes, in five forms, inside a block for an
  application that is not installed, for TextEdit and for Finder. A
  word of the language and a raw code compile to the same code in the
  three blocks. Six words of `Intrinsics.sdef` do not. Without the
  application, `type`, `any`, `specifier` and `rectangle` are names of
  the user, `location specifier` is refused, and `properties` is every
  `property`. TextEdit has script suites, so it does not have the five
  types either. So inside the block of such an application, a code
  gets the word of the language, or it keeps its code:

  ```
  tell application "Microsoft Outlook"
      make new «class trcp» with properties {type class:«constant eRTyRTto»}
      return «class pALL» of window 1
  end tell
  ```

  Before this rule the tool printed `type:` and
  `properties of window 1` there, with the words of `Intrinsics.sdef`.
  A script of GraphicConverter for Outlook has the first line. On a
  Mac without Outlook, the text with `type:` compiled to a record with
  a name of the user in the place of the code. The words of
  `Intrinsics.sdef` are still words that the application can have. So
  a variable named `type` is printed `|type|` in that block, which is
  a name on every Mac, and every `property` of an object keeps the
  code of its class.
* **Cocoa suites:** An application with script suites and no `.sdef`
  file, like TextEdit, gets more words from Cocoa: the standard suite
  (`document`, `make`), the text suite (`paragraph`, `attribute run`)
  and the types for printing (`print settings`). The standard suite is
  a script suite of Foundation, and the text suite is a script suite of
  AppKit. Cocoa makes the types for printing itself, from no file. The
  tool reads them in `CocoaStandard.sdef`, the standard suite for
  `.sdef` files, which has the same types. The standard suite has a
  class `color`, and the text suite has a property `color` with the
  same code. So inside a `tell` block for such an application, the word
  is the class: `color` alone is the class, also in a handler with a
  parameter named `color`, and the compiler refuses `set color to 3`.
  The property of the target is written `its color`
  ([6.2](#62-a-word-that-names-a-property)).
* **`use application`:** The line `use application "Finder"` makes the
  words of Finder known in the whole script. When two such lines bring
  the same word, and this word is not a word of the language, the word
  is ambiguous for the compiler. The tool prints its raw code outside a
  `tell` block.
* **`use script`:** The line `use script "Tools"` makes the words of
  the library known in the whole script, and
  `using terms from script "Tools"` makes them known in its block. The
  tool knows these words when it learned the library:
  `osatool terminology learn Tools.scptd` reads the `.sdef` file of the
  bundle ([6.4](#64-what-terminology-learn-reads-and-writes)). If not,
  it prints the codes.
* **Raw codes:** When no word is known for a code at some place, the
  tool prints the raw code: `«class brow»`, `«constant ****icnv»`,
  `«event fndrfupd»`, and `«property sdsk»` for a property of the
  target. A raw code compiles everywhere. To get words for an
  application that the tool does not know, let the tool learn that
  application.

**One code, several words:** A code does not have the same word in
every place:

* **By command:** The label of a parameter gets its word from its
  command. `'kocl'` is `new` for `make`, and `each` for `count`.
* **By enumeration:** An enumerator gets its word from its enumeration.
  In Standard Additions, `'asup'` is `application support` in the
  enumeration `'afdr'`, and `application support folder` in `'afdm'`.
* **By kind:** A class or a property, an enumerator and the label of a
  parameter can have the same four letters, and three words.
* **By application:** An application can give its own word to a code.
  `'home'` is `home` in Finder, and `home directory` in System Events.
  `'cRGB'` is `RGB color` in the language, and `color` in Terminal.
  Inside a `tell` block, the word of the application comes first.
  Outside, a word of the language comes before the word that Standard
  Additions has for the same code.

A word can also have two codes, and a code can have two spellings:

* In System Events, `desktop pictures folder` is `'dtp$'` and `'dtpQ'`.
  An `.sdef` file gives the second code with a `synonym` element
  ([6.4](#64-what-terminology-learn-reads-and-writes)). The word
  compiles to the first code, so the tool prints the second code in its
  raw form ([6.2](#62-a-word-that-names-a-property)).
* A command can list one code two times, with two spellings:
  `using delimiter` and `using delimiters`. The tool prints the first
  one.
* Old scripts write two events with other capital letters: `CoRedelo`
  and `CoRedoex`. The tool reads them as `coredelo` (`delete`) and
  `coredoex` (`exists`), which is the spelling of the dictionaries.

### 6.2 A word that names a property

A script can use a word of the language, or of Standard Additions, as
the name of a parameter or of another variable:

```applescript
on join(parts, quote)
    repeat with name in parts
        log quote & name & quote
    end repeat
end join
```

The compiler stores such a name as a code ([2.3](#23-parameters)). The
table of the language does not say which word names a property and
which word names a class. So the tool asks the compiler:
`Scripts/variable-words.py` compiles each word as the parameter of a
small handler, and keeps the 115 words that become a variable
(`variable_words` in `language.json`). 65 are words of the language, 55
are words of Standard Additions, and 5 are in both.

The handler of the script returns the word in parentheses:
`return (key)`. The lexer keeps the longest word that it knows, and
`return key` is one word, an enumerator of the language. Before the
script had the parentheses, it did not find `key` and `key kind`, and
the tool printed a variable with one of these names as
`«property kMsg»` or `«property kknd»`.

**A variable:** The tool prints a variable that has a code as follows:

| The code of the variable | The tool prints   |
|--------------------------|-------------------|
| has a word in the list   | `quote`           |
| has no word in the list  | `«property desk»` |

A code with no word in the list comes from a word of an application
(`desktop` inside `using terms from application "Finder"`), or from a
code in the source. The raw form compiles everywhere.

Inside a `tell` block, the application can give a word another meaning:
`folder` is a class of Finder, and `path` is a property of System Events
with another code. So the tool prints the word there only when the
application has it for the same code, and for no class.

A word of the list can be read with the word before it. `return key`
and `delete key` are enumerators of the language, and the compiler
refuses `return key kind`. In such a place the tool prints the raw
form, as it does for any word after another word (see "A word after
another word" below):

```
 on f(key, x)
     set key to x & key        the word
     return «property kMsg»    `return key` is the enumerator
     delete «property kMsg»    `delete key` is another one
```

`osacompile` was asked for the word and for the raw form of `key` and
of `key kind` in 51 places. The two forms compile to the same file in
every place but these two.

**A class:** A word of the list never names the class with the same
code ([2.4](#24-names-four-ways-to-reach-a-value)). So the printer
knows where a term stands:

| Where the term stands                     | The tool prints                                                                        |
|-------------------------------------------|----------------------------------------------------------------------------------------|
| the name of a property, a label, a global | the word: `name of x`, `{name:1}`, `quote`                                             |
| the type after `as`, the class of items   | the code, when the word is in the list: `x as «class pnam»`, `every «class pnam» of x` |
| a value that stands alone                 | the same: `set x to «class quot»`                                                      |
| a constant in the place of a name         | the same: `on f(«class quot»)`, and the word in the other cases: `on f(text, yes)`     |

Two classes of the language are read as every one of them when their
name stands alone: `styled text` is `every styled text`. So as a value
the class is `«class STXT»` or `«class itxt»`. After `as`, and as the
class of items, the word is the class: `x as styled text`.

The tool tells the global `quote` from the class `«class quot»` by the
instruction that reads the code: `PushGlobal` or `PushLiteral`.

A word that an application gives to another code stays the class of that
application: `tab` in Safari is `«class bTab»`, and the tool prints
`tab` for it there. The global `tab` has no word in that block. The
tool prints it as `«property tab »`: the compiler reads the raw form of
a property with the code of a global as the global (`PushGlobal`). We
compiled a dictionary made for the test, with a class named `tab`.

**A class and an enumerator:** A code of four bytes is a class or a
property. A code of eight bytes is an enumerator: the code of an
enumeration, then the code of one of its members. The compiler makes
another value from each. So the two kinds do not share their words,
even when they have the same four letters:

```
 «constant ****msng»  not `missing value`, which is «class msng»
 «class Kclk»         not `caps lock down`, which is «constant ****Kclk»
```

The tool prints these two raw forms, and Apple's tools print them too.

The tool prints the word of an enumerator only when a dictionary has
the whole code. The compiler makes the whole code from the word, and
it keeps the eight bytes of a raw form:

```
 yes                    the constant 'savoyes '
 «constant ****yes »    the constant '****yes '
 «constant abcdyes »    the constant 'abcdyes '
```

So `yes` for the last two lines compiles to another file. Before this
rule the tool looked for the second half alone when no dictionary had
the whole code, and it printed `yes` for the three lines. That lookup
also hid a fault of the reader of definition files. A code with a
control byte is written in hexadecimal there, and the reader joined the
text of the enumeration and the text of the enumerator:
`stic0x00000001` is no code. So `stop`, `note` and `caution` of
Standard Additions, and 31 keys of an old suite (`return key`), had no
whole code, and their words came from the second half. The reader now
makes the whole code from the two halves, and the built-in terminology
has the 34 codes. No source of the test data, of the fuzz corpus and of
the two lists of real scripts changes.

**A property of the target:** In a `tell` block, a word alone is not
always the property of the target:

```
 n                a variable of the script
 its n            a property of the target
 container        the class named `container`
 its container    a property of the target
 pi               a global of AppleScript
 its pi           a property of the target
 name             the property, in both forms
```

So the tool prints `its` before a name of the script, and before a word
that the compiler reads as something else when the word is alone. The
compiler was asked for each of the 215 words of the language table,
with `its` and without:

| The word alone                       | Words                                                                                                             | The tool prints |
|--------------------------------------|-------------------------------------------------------------------------------------------------------------------|-----------------|
| the property of the target           | `name`, `length`, `contents`, `version` and 47 others                                                             | `name`          |
| a class that has a plural name       | `class`, `item`, `date` and 18 others                                                                             | `its class`     |
| a class with no plural name          | `window`, `month`, `missing value`, `January`: 125 words                                                          | `its month`     |
| a global of AppleScript              | `pi`, `tab`, `space`, `quote`, `return`, `linefeed`, `result`, `minutes`, `hours`, `days`, `weeks`, `AppleScript` | `its pi`        |
| the property, but not after `return` | `key`, `key kind`                                                                                                 | `its key`       |

In a handler that has a variable with the same word, the word alone is
that variable, so the property keeps `its`: `its name`
([4.5](#45-a-variable-that-a-word-names)).

`key` and `key kind` alone are the property of the target:
`set y to key` compiles to the same code as `set y to its key`. But the
language has an enumerator named `return key`, and the lexer keeps the
longest word. So `return key` is this enumerator, and the compiler
refuses `return key kind`. With `its`, the line is the property in
every place.

A word of the language that is no property is a class. `version` is
one, but the word names a variable, so it is the property in every
place. A word of an application is a class when its dictionary declares
a class with this name (see "A word of an application" below). A
dictionary that an older version of the tool saved does not say it:
there, a word is known as a class only when it has a plural name. The
rule is the same outside a `tell` block, where `it` is the script.

**A word that is its own plural:** The name of a few classes is also
their plural ([6.5](#65-plural-names)): `text`, `styled text` and
`international text` in the language, `rich text` in Mail. With a
container, the compiler reads such a word as every object of the class:
`text of x` is `every text of x`. So the word cannot name the property
with the same code, and the tool prints this property in its raw form:
`«property ctxt» of x`. `Unicode text` is not its own plural:
`Unicode text of x` is a property of `x`. With no container, the word
alone is the class, so the tool prints `every text` there.

The name alone does not give this reading. The compiler reads a class
before `of` as the property with the code of the class: `item of x`,
`Unicode text of x`. It makes one exception, for the class with the
code `ctxt`, which it reads as every object
(`UASLiteral_CompileLocal`). So for a class of an application, the code
decides, and the plural name does not. The compiler stores the class of
an `.sdef` file before its plural (`TTermEntry::ScanNode`), and it
keeps the first of two terms with the same name, the same kind and the
same code (`TTermEntry::ShouldReplaceTerm`). So a word that is its own
plural is the class there. We compiled a dictionary made for the test:

| Class in the dictionary              | Source                  | What the compiler writes |
|--------------------------------------|-------------------------|--------------------------|
| `sheep`, plural `sheep`, code `shep` | `sheep of x`            | the property `shep` of x |
|                                      | `every sheep of x`      | every `shep` of x        |
| `ink`, plural `inks`, code `ctxt`    | `ink of x`, `inks of x` | every `ctxt` of x        |
| `goat`, plural `goats`, code `goat`  | `goat of x`             | the property `goat` of x |
|                                      | `goats of x`            | every `goat` of x        |

`styled text` and `international text` are another case: the compiler
reads these two words as every object in every place, also alone.

So the tool leaves `every` out for the three words of the language, and
for a class of an application that is named like its plural and has
the code `ctxt`: `rich text` in Mail. For a class that is named like
its plural with another code, it prints `every`: `every sheep of x`.
It prints the property with the code of such a class in its raw form,
`«property shep» of x`. This form is right also for an old dictionary
(`aete`), where the file gives the order of a class and of its plural.

Before a constant, the class with the code `ctxt` is not read as every
object. The compiler reads the word as the class, and it stores a
reference with no code ([1.5](#15-lists-records-and-blocks)). So the
tool keeps `every` before a constant, and it prints the stored
reference with the word:

| In the file                                        | The tool prints            |
|----------------------------------------------------|----------------------------|
| code: every text of the constant `"abc"`           | `every text of "abc"`      |
| a stored reference: `ctxt` of the constant `"abc"` | `text of "abc"`            |
| code: every text of a variable                     | `text of x`                |
| code: the property `ctxt` of a constant            | `«property ctxt» of "abc"` |

Inside a `tell` block for Mail, the same four rows are printed with
`rich text`: `every rich text of "abc"`, `rich text of "abc"`. A stored
reference whose class is `styled text` cannot be written with the word,
which is every object there. The tool prints it with the raw form of
the class: `«class STXT» of "abc"`.

Before this rule, the tool printed `text of "abc"` for the first row and
`«property ctxt» of "abc"` for the second row. Neither printed line
compiled back to the same file. The compiler was asked for each of the
215 words of the language, with `W of "abc"` and `every W of "abc"`:
only `text` is read in two ways. `styled text of "abc"` is every styled
text. The rule was first written for the word of the language only.
The framework showed that it is a rule of the code, and a script for
Mail confirmed it.

**A word that is not the name of a class in every form:** The lexer
gives each word one token (`TASLexer::CheckIdentifier`), and the
grammar has the token of a class name in every form of a reference.
The token comes from what the word is:

| The word is                | Token                    | Examples               |
|----------------------------|--------------------------|------------------------|
| a keyword of the dialect   | its own token            | `text`, `reference`    |
| a class                    | 81, `class name`         | `item`, `string`       |
| the plural name of a class | 757, `plural class name` | `items`, `styled text` |
| a property                 | 84, `property`           | `name`, `key`          |

The lexer looks among the keywords before it looks in the
dictionaries. Only the name of a parameter of the command that is
being read comes before a keyword. The keywords are the 118 texts of
the resource `TERM` of the dialect (`TASKeywordHash::Init`). The token
of a keyword is 100 plus its place in this list: 141 for `reference`,
206 for `text`. So `text` is a keyword in every `tell` block, also
where an application has a class with this name. The compiler prints
a keyword in its messages between quotation marks:
`Expected class name but found “text”.`

The grammar does not take these tokens in every form. The compiler was
asked for each of the 215 words of the language, in each form, with a
container and without, with the word and with the code of the class.
`yes` is for a line that compiles to the same file as the line with
the code:

| Form                 | `text`, `styled text` | `reference`                    |
|----------------------|-----------------------|--------------------------------|
| `text 2 of x`        | yes                   | no                             |
| `text "a" of x`      | yes                   | no                             |
| `text 2 thru 4 of x` | yes                   | no: `references 2 thru 4 of x` |
| `every text of x`    | yes                   | yes                            |
| `middle text of x`   | yes                   | yes                            |
| `text id 5 of x`     | no                    | no                             |
| `text named y of x`  | no                    | no                             |
| `some text of x`     | no                    | no                             |
| `text before x`      | no                    | no                             |

`international text` has the answers of `styled text`. A plural name
of any class has them too: `words 2 of x` compiles, and
`some words of x` does not.

Where the answer is `no`, the tool prints the class with its code:
`«class ctxt» id 5 of x`, `some «class STXT» of x`,
`«class obj » 2 of x`. Before this rule it printed the word, and the
printed source did not compile. The rule is for the word of the
language only. The word of an application for the code `ctxt` is the
name of a class in every form: `rich text id 5 of x` and
`some rich text of x`, in a `tell` block for Mail, compile to the same
file as the lines with the code.

`key` and `key kind` are properties, and the language has no class
with these names. The compiler refuses `x as key` and
`every key of x`: `Expected class name but found property.` They name
a variable, as every other property of the language does. So the tool
keeps the code of `«class kMsg»` and of `«class kknd»` in every place,
as it does for the class of any word that names a variable.

**A word of an application:** Inside a `tell` block, the compiler looks
for a word in the terminology of the application first, then in the
terminologies of the `use` lines, then in the language
(`TTerminologyContext::FindTermOrCore`). The terminology of an
application has one table of names. When two terms have one name, the
table keeps the term of the first kind in this order: a command, a
class, a property, an enumerator (`TTermEntry::ShouldReplaceTerm`). So
inside the block a word has one reading, and it is the reading of the
application:

| In the dictionary of the application       | Word                      | The compiler reads the word as |
|--------------------------------------------|---------------------------|--------------------------------|
| a `class`, a `record-type`, a `value-type` | `folder`, `RGB color`     | the class                      |
| a `property` or `contents`, and no class   | `desktop`, `startup disk` | the property                   |
| a class and a property with one name       | `color` in TextEdit       | the class                      |
| the plural name of a class                 | `folders`                 | every object of the class      |
| a command                                  | `keystroke`               | the command                    |

The compiler sorts the elements of a definition file in this way
(`TTerminology::ScanScriptingDefinition`, `TTermEntry::DoSubNodes`), and
the tool keeps for each code what its word names
([6.4](#64-what-terminology-learn-reads-and-writes)). Where the word
that the tool has for a code is not read as this code, the tool prints
the raw form.

`osacompile` was asked for the 474 words of Finder and of System
Events, each in 25 forms of a reference, inside a `tell` block: 11,850
small sources. Then it was asked for 8,142 sources with the same words
in the place of a property, and with the words of the language and of
Standard Additions inside the two blocks. A third set has the 152
enumerators of the two applications. Before the rules below, 4,571 of
the first sources, 7,970 of the second ones and 139 of the third ones
were printed as a text that compiles back to the same file. Now all of
them are. Six rules came from the first answers:

* **The word of a property is no class:** `desktop` is a property of
  Finder, and Finder has no class with this name. The compiler refuses
  `desktop 1 of x` and `x as desktop`
  (`Expected class name but found property.`), and it reads `desktop`
  alone as the property of the target. So the class with the code of
  such a property keeps its code in every place of a class:
  `«class desk» 1 of x`, `x as «class desk»`, `«class desk»`. 278 of
  the 474 words are such properties.
* **A code with two names:** A code can name a class and a property,
  with two names. Finder has nine such codes, for the icons of a file:
  `icl4` is a type, and `large 4 bit icon` is a property with the same
  code. The tool keeps both names. It prints `icl4 1 of x` for the
  class, and `large 4 bit icon of x` for the property.
* **A name that the lexer cannot read:** The lexer first cuts the
  source into parts (`TASFlexTokenizer::NextToken`). For a part that is
  a name, it asks the tables (`TASLexer::CheckIdentifier`). When the
  part can start a longer word, it adds the next part after one space,
  and it asks again (`TASLexer::NextToken`). So the compiler reads a
  word of a dictionary only when the word is such parts, with one space
  between them. A part is a name (`bit4`, `x_y`), a number (`12`,
  `1.5`), or one of the signs `&`, `+`, `-`, `*`, `/` and `=`. Finder
  has three classes with a hyphen: the compiler reads `desktop-object`
  as `desktop - object`. It cannot read `ICN#`, `read/write` or a name
  with a letter that is not ASCII. The tool does not know such a word,
  and it prints the code: `«class cdsk» 1 of x`, `«class ICN#» 1 of x`.
  We compiled a dictionary made for the test, with 35 enumerators:
  `Q & A` and `x 1.5 y` are read, and `Q&A`, `a.b`, `4bit` and `C++`
  are not.
* **A keyword:** The lexer looks among the keywords of the language
  before it looks in a dictionary. Finder has a type named `property`,
  and System Events has an enumerator named `text`: the compiler reads
  the keyword. The tool has the list of the keywords
  ([10.8](#108-built-in-terminology)), and it does not know a word of
  an application that is a keyword: `«class prop» 1 of x`,
  `«constant savfctxt»`.
* **The longest word:** The lexer keeps the longest word that it knows.
  `user ID` is a property of Standard Additions. So in a block for
  System Events, `user id 5 of x` is not the user with the id 5, and
  the compiler refuses the line. The tool looks at the word that comes
  after the class in a reference (`id`, `named`, `before`, `after`).
  When the two words start a longer word, the class keeps its code:
  `«class uacc» id 5 of x`. `message id` is such a property in Mail.
* **A word of the language with another code:** System Events has the
  property `POSIX path` with the code `'posx'`, and the language has it
  with `'psxp'`. It has the class `menu` with `'menE'`, and the
  language has `'cmnu'`. `keystroke` is a command there. Inside the
  block, the word is the one of the application. So the tool prints the
  code of the language in its raw form: `«class psxp» of x`,
  `«class cmnu» 1 of x`. A few words are printed with no dictionary
  (`running`, `path`, `name`, `version`): the rule is the same for
  them, and `«class prun» of x` is printed in a block for System
  Events, where `running` is `'runn'`.

Apple's tools print the word in each of these cases
([7.3](#73-what-is-known-to-differ-from-apples-tools)).

**A word with two codes:** A dictionary can give one word to two
codes:

| In the dictionary                                 | Word                                       | First code | Second code |
|---------------------------------------------------|--------------------------------------------|------------|-------------|
| a `synonym` element with a code                   | `desktop pictures folder` in System Events | `dtp$`     | `dtpQ`      |
| two enumerators of two enumerations               | `light` in System Events                   | `ftsslite` | `dystlite`  |
| an enumerator, and one of a file that is included | `standard` in System Events                | `enumlwst` | `ftssstnd`  |
| two enumerators of Standard Additions             | `frontmost application`                    | `appfegfp` | `afdmegfp`  |

Between two terms of one kind with one name, the table of names keeps
the first one of the file (`TTermEntry::ShouldReplaceTerm`). So the
word compiles to the first code. We compiled a dictionary made for the
test: the rule is the same for two properties of two classes, for two
classes and for two enumerators.

The tool keeps this order. When it reads a definition file, it notes
each code that comes second for its word
([6.4](#64-what-terminology-learn-reads-and-writes)). The printer writes
such a code in its raw form: `«class dtpQ» of x`, `«constant dystlite»`.
Before this rule the tool printed the word for both codes, and a script
with the second code compiled back with the first one. System Events has
five such codes by a synonym, and four such enumerators. The built-in
terminology has 32 second codes and 49 second enumerators.

* **An included file:** The compiler reads an included file at the
  place of its `xi:include` element. System Events includes
  `CocoaStandard.sdef` before its own suites. So `standard` is first
  the enumerator of the standard suite, and the enumerator of System
  Events with this name is the second one. `osacompile` was asked for
  both.
* **An enumerator with the name of a property:** The table keeps a
  property before an enumerator. The enumeration `sort` of Finder has
  eight enumerators with the name of a property: `creation date`,
  `size`, `name`, `kind`. Inside the block the word is the property,
  so the tool prints `«constant sortascd»`. `automatic` is such a word
  in System Events.
* **A dictionary with no order:** Two kinds of dictionary do not tell
  which code of a word comes first. For such a word the tool prints
  each code in its raw form, because the word compiles to one of the
  codes only, and it is not known which:
  `«constant appeblue»`, `«constant hicoblue»`. Before, it printed the
  word for both codes. A variable with the name of such a word still
  gets bars inside the block.
  * **Script suites:** The compiler does not read the two property
    lists. For an application with no `aete` resource and no
    definition file, it asks the application for its terminology with
    an Apple event (`GetAppTerminology`, which calls
    `GetTerminologyList` with the event `'gdte'`). Cocoa answers inside
    the application (`-[NSScriptSuiteRegistry aeteResource:]`,
    `_aeteDataForAllSuites`). It writes the suites in the order in
    which the application loaded them. Inside a suite, it sorts the
    commands, the classes and the properties of a class by name
    (`+[NSScriptSuiteDescription sortedClassDescriptions:]`,
    `+[NSScriptClassDescription _sortedAETEPropertyDescriptions:]`),
    so two terms with one name have no order from the sort. It writes
    the enumerations in the order of the keys of a dictionary
    (`+[NSScriptSuiteDescription _typeDescriptionsFromEnumerationImplDeclarations:presoDeclarations:valueTypeDeclarations:]`),
    which is not an order of the file. So the files do not tell which
    of two terms with one name comes first, inside a suite, between
    two suites of one application, and between its suites and those
    of Cocoa. The definition that `sdef` prints for such an
    application has another order again, and the compiler does not
    use it: `OSACopyScriptingDefinitionFromURL`, in the mode that the
    compiler asks for, answers with the error -192 for TextEdit. The
    tool notes no second code for a script suite. One built-in
    dictionary has such words: the suite of the Appearance pane has
    `blue` and `graphite` in two enumerations. No application with
    script suites of this Mac has one. A bundle with script suites
    and no program is not read by the compiler, so the order was not
    measured.
  * **A file of an older version:** A file that an older version of the
    tool saved has no list of second codes. Read the dictionaries again
    with `terminology learn` to get the words back for the first codes.
* **Two enumerators in one handler:** The compiler stores two
  enumerators with the same second half as one value, the first one
  that the handler has. `{light, «constant dystlite»}` is stored as two
  `ftsslite`, and `{«constant dystlite», light}` as two `dystlite`. The
  tool prints what the file has.

**A word after another word:** The lexer keeps the longest word that it
knows in every place of a line, also after a keyword
(`TASLexer::NextToken`). So a word that the tool prints after another
word can be read with that word, as one longer word:

| Printed line                                  | The compiler reads                                | What the compiler does                                                    |
|-----------------------------------------------|---------------------------------------------------|---------------------------------------------------------------------------|
| `return key of x`                             | `return key`, an enumerator of the language       | `Can’t get return key of x. Access not allowed.`                          |
| `set y to nearest`                            | `to nearest`, an enumerator of Standard Additions | `A application constant or consideration can’t go after this identifier.` |
| `if not arranged then`, in a block for Finder | `not arranged`, an enumerator of Finder           | it compiles the line to another code                                      |
| `on styles()`                                 | `on styles`, a property of the language           | `A “(” can’t go after this property.`                                     |
| `script code`                                 | `script code`, a property of the language         | `Expected end of line, etc. but found “script”.`, at `end script`         |

The part of the printer that writes a word does not know the word
before it. So the tool reads each line again once it is printed, as the
lexer reads it (`SourceFormatter.readable`). For each name of the user
and each word of a dictionary, it joins the word with the words around
it, and it asks the dictionaries of the place for a longer word. Only a
whole word counts: `new window target` is a property of Finder, and
`make new window` is still three words. When a word is read with the
word before it, the tool prints the line again with this word in
another form: bars around a name, and the code of a term.

```
 return «class kMsg» of x
 set y to |nearest|
 if not |arranged| then
 on |styles|()
 script |code|
```

Both forms compile to the same code as the word alone. The tool reads
every statement, the first line of a handler and of a script object, a
`property` line and a `global` line. `osadecompile` prints the word in
each of these cases
([7.3](#73-what-is-known-to-differ-from-apples-tools)).

A statement can have statements inside it, on lines of their own. The
tool reads the lines of the statement itself first, without the
statements inside it. Each of those is read when it is printed:

```
 try                       read with the `try` statement
     set y to nearest      read alone
     if x then             read with the `if` statement
         …
     end if
 on error                  read with the `try` statement
 end try
```

* A word that is found in a line of a block changes the whole block,
  with the statements inside it.
* A word that is found in a statement inside a block changes that
  statement only.
* A statement on one line shares its line with its one statement
  (`if a then b`, `tell a to b`). That statement is read alone first.
  Then the line is read up to the third word of that statement: the
  tool looks at three words before a word.

So the tool reads each line once, whatever the number of blocks around
it. Before, it read a block with all that is inside it, so it read a
line once for each block around it. The fuzzer found code with 512
`try` blocks one inside the other: the `bytecode` target took 24
seconds for these 4 KB, and it now takes 0.4 seconds.

The name of a command has no other form: a command has no raw form
that is a word, and bars make it a variable. So a call whose first
word is read with the word before it gets parentheses. System Events
has the command `key code`, and `return key` is an enumerator of the
language:

```
 return key code 36         Expected end of line but found identifier.
 return (key code 36)       the call
 return keystroke "a"       `return keystroke` is no word: no parentheses
 set y to key code 36       `to key` is no word either
```

The call in parentheses compiles to the same code as the call that
the source had. `osacompile` was asked for 13 such lines with the
commands `key code`, `key down` and `key up`, in a block for System
Events.

**What is not covered:** A word with two codes in a dictionary with no
order keeps the code of each, as told above: the tool cannot say which
code the word compiles to. A command with two codes for one name is
not looked for. No such case is known.

### 6.3 A dictionary that anyone can write

A learned word never replaces a built-in word.

Anyone can write a definition file. So this rule also holds for a file
that takes the name of something built in:

* an application with the name of a built-in application (`Finder.app`,
  in any letter case);
* a file with the name of a file whose words the system adds to
  applications: `Intrinsics.sdef`, or a suite of Cocoa
  ([6.1](#61-where-a-word-is-known)).

Such a file adds words only for the codes that had no word. It cannot
rename `do shell script` inside a `tell` block. And
`tell application id "com.apple.finder"` finds the built-in Finder,
whatever identifier another application claims. A creator code finds a
dictionary only for a name that no dictionary has, so it takes no
script away from an application that the tool knows by its name.

A saved file can also hold a picture, the icon of an old application.
The tool gives a program only a picture that it wrote itself
([6.4](#64-what-terminology-learn-reads-and-writes)).

### 6.4 What `terminology learn` reads and writes

```sh
osatool terminology learn /Applications ~/Applications
```

What `terminology learn` reads:

* A path is an application, a folder, or one definition file. The tool
  searches a folder to any depth.
* The tool reads both formats: `.sdef` files, and the older pairs of
  `.scriptSuite` and `.scriptTerminology` files.
* The tool also reads the old dictionaries, the `aete` resources of a
  file: see below.
* The tool follows a symbolic link to a folder when the link leads
  outside the folders that it searches, as `/Applications/Safari.app`
  does. It does not follow a link inside an application. So an
  application cannot send the scan to the rest of the disk.
* When the `Info.plist` of an application names its scripting
  definition (the key `OSAScriptingDefinition`), the system reads only
  that file. The script suites and the `aete` resources that the
  application still has are old files that nothing uses, and their
  words would not compile. So the tool ignores them too.
* The tool does not read a file larger than 64 MiB.

**Where a file belongs:** All the files of one application are one
dictionary, which has the name of the innermost bundle around the file:

```
 /Applications/Keynote.app/Contents/Resources/Keynote.sdef                           →  Keynote
 /System/Library/CoreServices/Database Events.app/…/Database.scriptSuite             ┐
 /System/Library/CoreServices/Database Events.app/…/DatabaseEvents.scriptSuite       ┴→ Database Events
 /Applications/Xcode.app/Contents/Applications/Instruments.app/…/Instruments.sdef    →  Instruments
 /System/Library/ScriptingAdditions/StandardAdditions.osax/…/StandardAdditions.sdef  →  StandardAdditions
 Tools.scptd/Contents/Resources/Tools.sdef                                           →  Tools
```

A file in an `.osax` bundle belongs to a scripting addition. A script
library that has words of its own is a bundle with an `.sdef` file:
`Tools` is the name that `use script "Tools"` has
([4.7](#47-tell-blocks-that-the-compiler-adds)). The tool also keeps the
identifier of an application, from the key `CFBundleIdentifier` of its
`Info.plist`, and its creator code, from the key `CFBundleSignature`
([6.1](#61-where-a-word-is-known)). Inside one dictionary, a code keeps
its first word: the tool reads the `.sdef` files first, then the script
suites, then the old dictionaries.

**An `.sdef` file** is XML: the text that `/usr/bin/sdef` prints. These
elements give words:

| Element                                        | What it gives                                                 |
|------------------------------------------------|---------------------------------------------------------------|
| `command`, with `name` and `code`              | a command: the code is an event class and an event identifier |
| `direct-parameter`, in a command               | the command has a direct parameter                            |
| `parameter`, with `name`, `code` and `type`    | a labeled parameter of the command                            |
| `class`, `record-type`, `value-type`           | a word for a class, with `name` and `code`                    |
| `property`, `contents`, with `name` and `code` | a word for a property                                         |
| `synonym`, with a `code` and no `name`         | a second code for the word of the element that holds it       |
| `enumeration`, with a `code`                   | the first half of the code of its enumerators                 |
| `enumerator`, with `name` and `code`           | an enumerator                                                 |
| `xi:include`, with `href`                      | suites that come from another file                            |

* **First and last:** Inside one file, a code keeps the first word that
  it gets, and a command keeps its last definition.
* **A word with two codes:** A word keeps the first code that it gets,
  as in the compiler (`TTermEntry::ShouldReplaceTerm`). The tool notes
  each other code of the word: the code of a `synonym` element, the
  second of two classes or of two properties with one name, and the
  second of two enumerators with one name
  ([6.2](#62-a-word-that-names-a-property)).
* **Examples:** `contents` gives `selected tab` to a window of Terminal.
  `record-type` gives `dialog reply`, and `value-type` gives
  `specifier`.
* **A class or a property:** The compiler makes a class from a `class`,
  a `record-type` and a `value-type`, and a property from what is
  inside one: a `property` or `contents`
  (`TTerminology::ScanScriptingDefinition`, `TTermEntry::DoSubNodes`).
  A `class-extension` has no name: it gives only its properties
  (`TTermEntry::NodeIn`). The tool keeps for each code the name of its
  class, and whether it names a property. A code can have both, with
  two names ([6.2](#62-a-word-that-names-a-property)).
* **A type:** The tool prints a parameter whose `type` is `boolean`
  with `with` or `without`, when its value is `true` or `false`.
* **Included files:** Many applications get the standard suite
  (`window`, `document`, `close`) with an `xi:include` of
  `/System/Library/ScriptingDefinitions/CocoaStandard.sdef`. The tool
  reads an included file only when it is an `.sdef` file of this Mac.
  Its `href` is a `file:` address, or a path from the folder of the
  file. The words of the file are added at the place of the
  `xi:include` element, as the compiler does: a word of that file is
  the first one for the elements that come after it.
* **Depth:** A word is a few elements deep: `dictionary`, `suite`,
  `class`, `property`, `synonym`. The tool does not keep an element
  that is more than 16 levels deep.

**A script suite** is two property lists with the same name and the
same keys. The `.scriptSuite` file has the codes, and the
`.scriptTerminology` file has the words:

```
 suite          Classes.Document.AppleEventCode          "docu"
 terminology    Classes.Document.Name                    "document"

 suite          Commands.Copy.AppleEventClassCode        "core"
 suite          Commands.Copy.AppleEventCode             "clon"
 terminology    Commands.Copy.Name                       "duplicate"
```

* **`Classes`:** Each class has an `AppleEventCode`. Each entry of its
  `Attributes`, `ToOneRelationships` and `ToManyRelationships` has one
  too. The terminology file gives a class its `Name`, and its
  `PluralName` when it has one.
* **`Commands`:** Each command has an `AppleEventClassCode` and an
  `AppleEventCode`. `UnnamedArgument` says that the command has a
  direct parameter. Each entry of `Arguments` has an `AppleEventCode`
  and a `Type`: `NSNumber<Bool>` for a boolean.
* **`Enumerations`:** Each enumeration has an `AppleEventCode`, and
  `Enumerators`: a code for each name.
* **`Synonyms`:** This key is in the terminology file only. It gives a
  `Name` and a `PluralName` to a code. It names a class that the suite
  has no object for, like `paragraph` in the text suite.

A class and an entry of `Synonyms` are classes. An entry of
`Attributes` or of a relationship is a property.

The tool omits an entry that has no `Name` in the terminology file, or
whose code is not four bytes. A `.scriptSuite` file with no
`.scriptTerminology` file beside it gives no word.

**An old dictionary** is an `aete` resource ("Apple event terminology
extension"). An application of the classic Mac OS has its words there,
and so does a Carbon application of Mac OS X. The compiler of today
still reads one: `Thing.app/Contents/Resources/Thing.rsrc` gives words
to an application. The tool finds the resources in four places:

```
 Thing/..namedfork/rsrc    the resource fork of a file
 Thing.rsrc                a resource file: the resources are the data of the file
 Thing 2.1.bin             a MacBinary file, which holds the two forks of a file
 ._Thing                   an AppleDouble file, which holds the resource fork of `Thing`
```

* **In a folder:** The tool opens a file that has a resource fork, and
  a file whose name ends with `.rsrc` or `.bin`, or starts with `._`.
  The listing of the folder tells which ones these are. A file is then
  read in full only when its first 128 bytes start a resource file, a
  MacBinary file or an AppleDouble file.
* **A volume with no resource forks** keeps the fork of the file
  `Thing` in the file `._Thing`, and its listing gives no fork for
  `Thing`. So the tool reads the fork from the AppleDouble file.
* **By name:** A file that is named is read for its resources, whatever
  its name.
* **The name of the dictionary:** A MacBinary file keeps the name that
  the file had. A name of the classic Mac OS has no extension:
  `CodeWarrior IDE 2.1` is the whole name. A resource file in a bundle
  belongs to the bundle, like an `.sdef` file.

A resource is a list of suites, and each suite has four lists:

```
 header                    version, language, script, the number of suites
 suite                     name, description, code, level, version
 ├─ events                 name, description, class and ID, reply, direct parameter
 │  └─ parameters          name, keyword, type, description, flags
 ├─ classes                name, code, description
 │  ├─ properties          name, code, type, description, flags
 │  └─ elements            class, key forms
 ├─ comparison operators   name, code, description
 └─ enumerations           code
    └─ enumerators         name, code, description
```

A text is one byte for its length, then its bytes in MacRoman. A code
and a number start at an even place, so a text can have one byte more
after it. The SDK has the template of Apple for this layout,
`AEUserTermTypes.r`: `Rez` makes a resource with it, and `DeRez`
prints one.

An event is a command, with a direct parameter when the type of that
parameter is not `null`. A parameter of the type `bool` is a boolean. A
comparison operator gives no word: the language has these words.

A dictionary can define a code twice, and a word twice. The compiler
of Apple was asked what it does then: a stub application with a
resource file is enough for the question, and
`Tests/testdata/aete/Thing.r` has one case for each rule.

* **A command** keeps its last definition, with the parameters of that
  one only. Inside a command, a keyword keeps its first name.
* **A class and a property** keep their last name. In an `.sdef` file,
  the first one stays. A class and a property with one code have the
  name of the class.
* **A plural name** is a second class with the same code, and with one
  property: the code `c@#!`, and the flag `plural`. A class has no
  plural name when the resource gives none. A class that has a plural
  name only is named by it: `every bolts`.
* **An enumerator** keeps its last name in its enumeration.
* **A word with two codes** compiles to its first code, as in an
  `.sdef` file, and the tool notes each other code
  ([6.2](#62-a-word-that-names-a-property)).
* **The property `c@#!`** with no flag tells what the class inherits
  from. Many dictionaries name it `<Inheritance>`, which is no word of
  a script. Apple's tools print this name. The tool prints the code.

A file can have several `aete` resources:

* **The language:** The header has a language and a script. An old
  scripting addition of Apple has one resource for English, one for
  French and two for Japanese. The tool reads the English ones. A file
  with none gives the words of its other resources in the Roman
  script.
* **The number:** The compiler of macOS reads the resource 0 and no
  other. Applications of the classic Mac OS used other numbers: Find
  File has its words in the resource 128, and Apple System Profiler in
  the resource 1100. So the tool reads every resource, the resource 0
  first, and a code keeps the word of the first resource that has it.
* **Compressed:** System 7 can keep the data of a resource compressed.
  Such data starts with `A8 9F 65 72`, and Apple shipped its own
  scripting additions that way. macOS does not expand this form:
  `DeRez` prints the compressed bytes. The tool does not read such a
  resource, and it says so:
  `4 aete resources are compressed, and they are not read`.

**A plug-in** gives its words to its application. On the classic
Mac OS, a running application can answer for its terminology itself,
with its own `aete` resource and those of its plug-ins. On a disk, the
creator of a file tells whose it is:

```
 Metrowerks CodeWarrior/
 ├─ CodeWarrior IDE 2.1            APPL  CWIE    the application
 └─ CodeWarrior Plugins/
    └─ Preference Panels/
       └─ 68K CodeGen              PanL  CWIE    its words go to "CodeWarrior IDE 2.1"
```

A file that is no application gives its words to the application with
the same creator in the nearest folder around it, also when that
application has no words of its own. A file with no such application
keeps a dictionary of its own name. With the panels, a script of
CodeWarrior reads as its author wrote it:

```applescript
Set Preferences of panel "68K CodeGen" to {Peephole Optimizer:false}
```

One creator belongs to another application: the Finder of System 7.5
has most of its words in the file `Finder Scripting Extension`, whose
creator is `fsfx`.

The dictionary of an application keeps the creator of its file, for
the scripts that name another version of it
([6.1](#61-where-a-word-is-known)). A dictionary of another file keeps
none: every scripting addition has the creator `ascr`, and a document
has the creator of its editor.

**The icon** of an application of the classic Mac OS is kept with its
dictionary. No Mac of today has the application, so the system has no
icon for it, and Script Decompiler app shows the kept one in its list
of dictionaries. A file holds several icons, its own and those of its
documents. Its bundle resources tell which one is its own:

```
 FREF 128    APPL, icon 0   ┐
 BNDL 128    icon 0 → 128   ┴→  ICN# 128    the icon in black and white, and its mask
                                icl8 128    32 × 32 points, each with one of 256 colours
```

The saved file keeps the icon as a PNG picture of about 300 to 600
bytes, in base64. `decompile` never reads it. When a program asks for
the icon, the tool reads the picture point by point, takes only the
256 colours of the classic Mac OS, and writes the picture again. So
the system draws a picture of the tool, whoever wrote the file.

* **A plug-in:** Its words take the icon of their application, as they
  take its name.
* **No icon:** The Finder has no bundle resources, and a scripting
  addition has no icon of its own. An icon in the compressed form of
  System 7 is not read. An application bundle keeps none, because the
  system has its icon.

**A saved file** that is a zlib stream is refused when it expands to
more than 64 MiB.

The tool saves what it learns in
`~/Library/Application Support/osatool/terminology.json`. From then on,
`decompile` uses this file. `disassemble` uses it too, for the words in
its comments.

**A tool of an application group** saves what it learns in the folder
of the group instead, so that an application of the group reads and
writes the same file:

```
~/Library/Group Containers/<group>/Library/Application Support/terminology.json
```

The tool uses this file when both of these are true
(`ApplicationGroup`):

* The signature of the tool has the entitlement
  `com.apple.security.application-groups`, with the group. The release
  build has it when it is signed: `osatool.entitlements` names the
  group `<team>.com.melomac.osatool`.
* The group starts with the team of the signature and a period. macOS
  then lets the tool read and write the folder, and it does not ask
  the user.

Any other tool keeps its own file: a build of `swift build` has no
entitlement, and macOS refuses the folder of a group to a program that
does not claim the group.

The folder of the group may not be there: no application of the group
ran yet. Then:

* `decompile` and `disassemble` make nothing. They read the own file
  of the tool, as before.
* `terminology learn` asks macOS for the folder, and macOS makes it.
  `terminology learn` saves the new dictionaries there, with the
  dictionaries of the own file. It prints how many it copied. An
  application of the group that is installed later finds the file.

The tool calls `containerURL(forSecurityApplicationGroupIdentifier:)`
for the folder. macOS refuses a folder that a program makes itself in
`~/Library/Group Containers`, also to a program that claims the group.

It is one file or the other. When the folder of the group is there,
the tool does not read its own file any more. The own file stays where
it is, for a tool that has no group.

The tool copies its own file one time only, when it makes the folder.
When an application made the folder first, the tool copies nothing.
`terminology learn` takes a saved file like an application, so this
command copies the dictionaries of the own file to the file of the
group:

```sh
osatool terminology learn ~/Library/Application\ Support/osatool/terminology.json
```

The file of a group can have two dictionaries of one name, which the
application keeps for two applications of that name. `terminology learn`
leaves both as they are. When it learns an application of that name, the
new dictionary replaces both.

* When an application is scanned again, the new scan replaces the
  earlier one.
* For each dictionary, the file has the list `terms`, with one word for
  each code, and two lists that say what a word names: `classes`, with
  the name of the class of a code, and `properties`, with the codes
  that name a property. A file that an older version of the tool saved
  has `terms` only. The tool reads it as before: there, a word is a
  class only when it has a plural name, and the first rule of
  [6.2](#62-a-word-that-names-a-property) for the words of an
  application is not applied to the other words. Let the tool learn the
  application again to get the two lists.
* Two more lists have the codes that come second for their word:
  `second_codes` for a class or a property, and `second_constants` for
  an enumerator. A file that an older version of the tool saved has no
  such list, and a dictionary from script suites has none either. A
  word with two codes is then printed as a code for each
  ([6.2](#62-a-word-that-names-a-property)). Let the tool learn the
  application again to get the lists.
* A learned word never replaces a built-in word
  ([6.3](#63-a-dictionary-that-anyone-can-write)).
* `--builtin-terminology` makes both commands ignore the saved file.

**`terminology list`** prints the dictionaries of the saved file, one on
each line, and then how many they are, with the path of the file:

```
Keynote  com.apple.iWork.Keynote   42 commands   310 terms   95 enumerators  /Applications/Keynote.app
Thing    -                          4 commands    31 terms    6 enumerators  /Users/me/Thing.sdef
2 dictionaries in /Users/me/Library/Application Support/osatool/terminology.json
```

A line has the name of the dictionary, the identifier of its
application (`-` when it has none), how much the dictionary has, and
where it was read from: the application of its first file, or else that
file. The built-in dictionaries are not in the saved file, so the
command does not print them. In a terminal, a character of a name that
changes how the text around it is shown is printed as a mark
([5.7](#57-characters-that-hide-text)).

**`terminology delete`** takes dictionaries out of the saved file. A
dictionary is named by one of the texts of its line:

* its name, or the identifier of its application, whatever the case of
  the letters;
* where it was read from, or one of its files.

```sh
osatool terminology delete Keynote com.example.thing
osatool terminology delete /Volumes/Old/Pages.app
osatool terminology delete --all
```

A name deletes every dictionary that has it. For two applications of
one name, the place of one of them deletes that one alone. When a text
names no dictionary, the command deletes nothing, and its exit status
is 1. `--all` deletes every dictionary. When no dictionary is left, the
command deletes the saved file.

Both commands work on the file that `decompile` reads: the file of the
group when the folder of the group is there, or else the own file of
the tool. They make no folder.

`terminology learn --output file` writes to that file, and does not
change the saved file. Two options make the file smaller. The tool reads every form:

* `--compact` writes the JSON on one line, without spaces;
* `--compress` writes the file as a zlib stream.

`terminology learn` also accepts a file that `terminology learn` wrote,
in place of an application. For example, this command writes a saved
file again in the small form:

```sh
osatool terminology learn --compact --compress --output small.sref saved.json
```

The built-in terminology is a file of this small form. It is stored
inside the program, in a section of the executable file
([10.8](#108-built-in-terminology)). So the tool is a single file.

### 6.5 Plural names

A class has a name and a plural name: `item` and `items`. The tool
prints a range with the plural name, when a dictionary has one:
`items 2 thru 4 of x`.

Where a plural name comes from:

* **An `.sdef` file:** The plural name is the attribute `plural` of the
  `class` element. Without this attribute, it is the name with an `s`.
  The compiler has the same rule (`sdef::plural`). We compiled a
  dictionary made for the test: for a class `pig` with no attribute,
  `pigs of x` is every pig of x.
* **A value type and a record type:** The compiler gives a plural name
  to a `value-type` and to a `record-type` element too
  (`TTermEntry::ScanNode`): `colors` in System Events, and `points` in
  every application with an `.sdef` file, from `Intrinsics.sdef`. So
  inside a `tell` block for such an application, `points` is a word,
  and a variable with this name needs bars: `set |points| to 1`. Before
  this rule the tool had a plural name only for a `class`, and it
  printed the variable without bars. The built-in terminology got 82
  plural names in this way.
* **A class with the code of a property:** Such a class has the plural
  of its own name: `icl4s` for the type `icl4` of Finder, whose code
  first has the word `large 4 bit icon`. The name of the class is a
  word too: a variable named `icl4` is printed `|icl4|` inside the
  block.
* **Standard Additions:** The compiler does not read the `.sdef` file
  of a scripting addition. `RebuildDynamicTerms` asks the system for
  the words of the scripting additions. It gets a list of `aete`
  resources, which `TTerminology::ScanTerminologyHandleList` reads. The
  `aete` resource of Standard Additions has a plural name only where
  the `.sdef` file has the attribute: `web pages`,
  `Internet addresses`. So `URL` and `POSIX file` have no plural name.
  The compiler reads `URLs of x` as a variable, and it refuses
  `POSIX files of x`. `Scripts/compiler-words.py` takes these two names
  out of the built-in terminology ([10.8](#108-built-in-terminology)).
* **A script suite:** A class and an entry of `Synonyms` can give a
  `PluralName` ([6.4](#64-what-terminology-learn-reads-and-writes)). An
  application with script suites does not get the types of
  `Intrinsics.sdef`: we compiled a bundle made for the test, with the
  suites of TextEdit, and `points` is a plain name inside its block.
* **The language:** `language.json` has only the singular names. So the
  tool has a fixed list for the classes of the language, by their code:

```
 'cobj'  items            'list'  lists        'file'  files
 'cha '  characters       'reco'  records      'furl'  file URLs
 'cwor'  words            'long'  integers     'pcls'  classes
 'cpar'  paragraphs       'doub'  reals        'scpt'  scripts
 'citm'  text items       'nmbr'  numbers      'capp'  applications
 'ctxt'  text             'bool'  booleans     'cRGB'  RGB colors
 'TEXT'  strings          'ldt '  dates        'obj '  references
 'utxt'  Unicode text     'alis'  aliases
```

A class with no plural name is written with its name in a range:
`POSIX file 2 thru 4 of x`, `type class 2 thru 4 of x`. The list had
`classes` for `type class`. But `classes` is the plural name of `class`
only, which has another code: the printed range compiled to another
file.

Two rules decide which plural name is used:

* **The language first:** For a class of the language, the plural name
  of the language is used: `text 1 thru 2`, not `texts 1 thru 2`. An
  application cannot change the plural of `text`.
* **One plural for one word:** A plural name belongs to the word that
  it is the plural of. When an application gives another word to a
  code, the plural of the first word is not used.

The name of a few classes is also their plural: `text`, `styled text`
and `international text` in the language, and `rich text` in Mail.
`Unicode text` is in the list because a range is written with it, but
it is not its own plural. [6.2](#62-a-word-that-names-a-property) says
how the compiler reads such a word: for a class of an application, its
code decides, not its plural name.

## 7. From the code back to the source

### 7.1 Two checks

The tests that call Apple's tools ([10.6](#106-tests)) check the source
that the tool prints in two ways:

```
script.scpt ── osatool ──▶ source ── osacompile -x ──▶ the same data?
source ── osacompile ──▶ editable script ── osadecompile ──▶ the same text?
```

"The same data" means the whole content of the two compiled files, not
only the instructions: the literals, the names of the parameters and of
the variables, the properties and the script objects. The comparison
ignores three things, because two scripts that are compiled from the
same source do not share them:

* the tree that an editable script keeps to print its text;
* the tree of a script object that is created inside a handler;
* the content of an alias to an application.

### 7.2 What a compiled script does not keep

A run-only script does not keep the way its author wrote it. In each row
of these tables, the two forms compile to the same data. So the tool
cannot know which form the author wrote, and it always prints the first
form.

**Operators:**

| The tool prints         | The author may have written                                                      |
|-------------------------|----------------------------------------------------------------------------------|
| `a = b`                 | `a is b`, `a is equal to b`, `a equals b`                                        |
| `a ≠ b`                 | `a is not b`, `a isn't b`, `a is not equal to b`, `a does not equal b`, `a /= b` |
| `a < b`                 | `a is less than b`, `a comes before b`                                           |
| `a > b`                 | `a is greater than b`, `a comes after b`                                         |
| `a ≤ b`                 | `a <= b`, `a is less than or equal to b`, `a is not greater than b`              |
| `a ≥ b`                 | `a >= b`, `a is greater than or equal to b`, `a is not less than b`              |
| `a starts with b`       | `a begins with b`                                                                |
| `b contains a`          | `a is in b`, `a is contained by b`                                               |
| `not (a contains b)`    | `a does not contain b`, `a doesn't contain b`                                    |
| `not (b contains a)`    | `a is not in b`, `a is not contained by b`, `a isn't contained by b`             |
| `not (a starts with b)` | `a does not start with b`                                                        |
| `not (a ends with b)`   | `a does not end with b`                                                          |

**Object specifiers:**

| The tool prints                    | The author may have written                            |
|------------------------------------|--------------------------------------------------------|
| `item 1 of x`, `item -1 of x`      | `first item of x`, `last item of x`                    |
| `item 2 of x`, `item 10 of x`      | `second item of x`, `2nd item of x`, `tenth item of x` |
| `window 1`                         | `front window`                                         |
| `every item of x`                  | `items of x`                                           |
| `every integer of x`               | `every integer in x`                                   |
| `text of x`                        | `every text of x`                                      |
| `items 1 thru 2 of x`              | `items 1 through 2 of x`, `item 1 thru 2 of x`         |
| `window before window 2`           | `window in front of window 2`                          |
| `window after window 1`            | `window behind window 1`                               |
| `every file of x whose name = "a"` | `every file of x where its name is "a"`                |
| `name`, in the test of a filter    | `its name`, `name of it`                               |
| `name of me`                       | `my name`                                              |
| `length of x`                      | `x's length`                                           |

**Statements and calls:**

| The tool prints                                          | The author may have written                            |
|----------------------------------------------------------|--------------------------------------------------------|
| statements at the top level                              | `on run` … `end run` at the end                        |
| statements at the top level                              | the same inside `using terms from`                     |
| `if x then` … `end if`                                   | `if x then statement`                                  |
| `tell x` … `end tell`                                    | `tell x to statement`                                  |
| `else if y then`                                         | `else`, with one `if y then` … `end if` alone in it    |
| `try` … `end try`                                        | the same with `on error` and no statement after it     |
| `copy x to y`                                            | `put x into y`                                         |
| `considering a but ignoring b`                           | `ignoring b but considering a`                         |
| `count x`, `ASCII number x`, `set eof f to 0`            | `count of x`, `ASCII number of x`, `set eof of f to 0` |
| `exists window 1`                                        | `window 1 exists`                                      |
| `my f(1)`, `x's f(1)`                                    | `f(1) of me`, `f(1) of x`                              |
| `with strict`, `without strict`, in a call               | `given strict:true`, `given strict:false`              |
| `running of application x = true`                        | `application x is running`                             |
| the value of a property: `property b : 4`                | an expression: `property b : a * 2`                    |
| `use application "X"` and `property f : application "X"` | `use f : application "X"`                              |
| `using terms from scripting additions` around a handler  | one block around several handlers, or around more      |
| `local a, b` as the first line of a handler              | the line in another place, or with fewer names         |
| the parentheses Apple prints                             | more parentheses                                       |
| no empty line between statements                         | empty lines                                            |

The compiler stores `application "X" is running` as the test
`running of application "X" = true`, and `is not running` as the same
test with `≠`. For an application that is named by a text, the tool
prints `is running`. For an application that is named by a variable, it
prints the test, as in the table.

Some forms look like a pair of these tables, but the compiler writes
other code for them. The tool prints each form with its own words:

| The tool prints                                       | It is not the same code as                                          |
|-------------------------------------------------------|---------------------------------------------------------------------|
| `count each item of x`                                | `count every item of x`                                             |
| `number of every item of x`                           | `count every item of x`                                             |
| `folder named n`                                      | `folder n`                                                          |
| `else`, with an `if` block and other statements in it | `else if`                                                           |
| `text item delimiters`                                | `text item delimiters of AppleScript`, `text item delimiters of me` |

`folder named n` is the key form of [3.4](#34-instruction-set). One of
its four values is a constant that says how the key is read: `name` for
`named`. `folder n` is the index form.

The row of `on run` … `end run` holds for a run handler that is the
last declaration and has no parameter ([2.1](#21-tables)). The tool
prints the `on run` line for every other run handler:

* a run handler that is not the last declaration;
* a run handler with parameters: `on run argv`, `on run {a, b}`;
* a run handler whose last line is an empty line or a comment. Before
  `end run`, that line is the last line of a block, and the compiler
  writes `StoreResult` and `GetResult` for it ([4.1](#41-blocks)).
  After the statements of a script, the same line has no code. So
  this code at the end of a run handler shows the `on run` line;
* a run handler that defines a script object by a statement outside
  every block. Among the declarations of a script,
  `script s` … `end script` is an entry of the table, which no statement
  makes ([2.5](#25-two-kinds-of-script-objects)).

**A script that was saved after a run:** A script that runs keeps the
values of the variables of its run handler: each one becomes an entry
of the table, after the entries that the compiler made. Some programs
save the script again after a run, and the file then holds these
values. The tool prints each one as a property, after the handlers,
and it prints the `on run` line, because the run handler is no longer
the last entry:

```applescript
on run
    tell application id "org.videolan.vlc"
        set rawTrackInfo to name of current item
        set trackInfo to my explode(" - ", rawTrackInfo)
    end tell
end run

property rawTrackInfo : "Peter Frampton - Show Me The Way.mp3"
property trackInfo : {"Peter Frampton", "Show Me The Way.mp3"}
```

No source makes such a file: the compiler gives no value to a
variable. This text is the nearest one. A property that is declared
after the handler is not known inside it, so the names stay globals
there, and the code is the same. The compiled text has the same
entries with the same values. Two scripts of an application were
compiled back: each file differs from the original only by empty
places. The table of a script that ran has more places than entries,
and so has a list that grew ([1.5](#15-lists-records-and-blocks)). The
file does not tell such a value from a property that the author
declared after the run handler, so the tool does not say which one it
is.

A run can also store a reference to an object of an application that
has no `a reference to` around it. The compiler works out the value of
a property when it compiles the source, so these two lines are not the
same:

```applescript
property a : a reference to line 1 of document 1 of application "BBEdit"
property b : character 63 of document 1 of application "BBEdit"
```

For `a`, the compiler stores the reference. For `b`, it sends an event
to the application, which starts if it does not run, and it stores the
answer. One script of an application holds such a value. The compiler
refused its printed source with the answer of the application: "BBEdit
got an error: Can’t get character 63 of text document 1. (-1728)".

So the tool does not print the line `b`. In the value of a property, it
prints `a reference to` before a stored reference
([1.5](#15-lists-records-and-blocks)) to an object that an application
has. The printed source then compiles with no event. The
compiled value is the same reference, inside the object that
`a reference to` makes: no source gives the stored form again. In the
code of a handler, a stored reference is read when the handler runs,
and the tool prints it as it is.

An editable script keeps more: its stored source has the form that the
author wrote, and the comments
([2.6](#26-the-stored-source)). The tool takes from it the comments, the
empty lines, and where a `using terms from` block ends in a handler.
It also takes the form of a whole statement, and prints what the author
wrote:

| The author wrote                              | From the code alone, the tool prints      |
|-----------------------------------------------|-------------------------------------------|
| `if x then y`                                 | `if x then` … `end if`                    |
| `tell x to y`                                 | `tell x` … `end tell`                     |
| `get x`, as a statement                       | `x`                                       |
| `to f()` … `end f`                            | `on f()` … `end f`                        |
| `on run` … `end run`, as the last declaration | statements at the top level               |
| statements in a script object                 | `on run` … `end run` in the script object |

The compiler was asked for each row: the two forms compile to the same
file, whatever the statement is. A run handler has two forms only when
it is the last declaration: the compiler puts the statements of a
script after everything else.

After `if x then` and after `tell x to`, the compiler takes any one
statement, also a block. The block then ends on its own last line, and
the tool prints it in the same way:

```applescript
if a then repeat 2 times
    log 1
end repeat
```

The tool also takes the words of an expression, where two ways to
write it are the same code:

| The author wrote                                              | From the code alone, the tool prints           |
|---------------------------------------------------------------|------------------------------------------------|
| `first item of x`, `tenth item of x`                          | `item 1 of x`, `item 10 of x`                  |
| `last item of x`                                              | `item -1 of x`                                 |
| `2nd item of x`, `11th item of x`                             | `item 2 of x`, `item 11 of x`                  |
| `front window`, `back window`                                 | `window 1`, `window -1`                        |
| `items of x`                                                  | `every item of x`                              |
| `x's name`, `name in x`                                       | `name of x`                                    |
| `my name`                                                     | `name of me`                                   |
| `its name`, in a `tell` block                                 | `name`                                         |
| `a is b`, `a is equal to b`                                   | `a = b`                                        |
| `a is not b`, `a is not equal to b`                           | `a ≠ b`                                        |
| `a is less than b`, `a comes before b`                        | `a < b`                                        |
| `a is greater than b`, `a comes after b`                      | `a > b`                                        |
| `a is less than or equal to b`, `a does not come after b`     | `a ≤ b`                                        |
| `a is greater than or equal to b`, `a does not come before b` | `a ≥ b`                                        |
| `a is not greater than b`, `a is not less than b`             | `a ≤ b`, `a ≥ b`                               |
| `a begins with b`                                             | `a starts with b`                              |
| `a is in b`                                                   | `b contains a`                                 |
| `a does not contain b`, `a is not in b`                       | `not (a contains b)`, `not (b contains a)`     |
| `a does not start with b`, `a does not end with b`            | `not (a starts with b)`, `not (a ends with b)` |
| `the x`                                                       | `x`                                            |

The record of such an expression says which words the source has, and
where the code of the expression ends ([2.6](#26-the-stored-source)).
The tool gives the form to the expression that an instruction makes at
that offset ([10.3](#103-how-decompile-works)). The stored source
keeps one form for several words: the tool prints `a is equal to b`
for `a equals b`, `a is not b` for `a isn't b`, `a is in b` for
`a is contained by b`, and `a does not start with b` for
`a does not begin with b`. Apple's tools print the same.

The stored source is data of the file, and a file made by hand can
give any form to any expression
([5.8](#58-a-stored-source-that-is-not-the-source)). So the tool
prints a form only where the compiler was asked that the form is the
same code. In every other place it prints the form of the code alone.

**An object given by its place:**

* the place is a whole number that the code writes: not a variable,
  not a real number;
* for a word, the place is 1 to 10, or -1 for `last`;
* for `front`, the place is 1, and for `back`, it is -1;
* the class is a word of a dictionary, or a code. After `first`, the
  compiler does not read a name of the user: `first |a| of x` does not
  compile;
* the class is not its own plural ([6.2](#62-a-word-that-names-a-property)).
  The compiler takes `first text of x`, and it refuses
  `last text of x` and `front styled text of x`: "Expected class name
  but found plural class name." Such a class keeps the number after
  it: `text -1 of x`.

**A plural name:** `items of x` is printed when the dictionaries where
the script is have a plural name for the word of the class, and when
this name is no other word there: no class, no property, no
enumerator, no command and no keyword
(`Registry.isOnlyPlural`). The compiler keeps one reading for a word:
inside a `tell` block, `properties` is a property of every
application, and not every `property`.

**`x's`, `my` and `its`:**

* An owner that is a reference with `of` has parentheses:
  `(item 1 of x)'s name`. Without them, `item 1 of x's name` is
  `item 1 of (name of x)`. An owner with no `of` needs none, and the
  compiler reads `'s` with the whole reference before it:
  `x's item 1's name`, `my q's name`.
* The object after `before` or `after` is written with `of`:
  `item after x's item 1` is `item 1 of (item after x)`.
* An end of a range is written with `of`, and so is a property that
  is an index or a key: `character its id of x` does not compile.
* A call to a handler keeps its form: `x's f(1)`, also for
  `f(1) of x`.

**The words of a comparison:**

* A right side that starts with a word that the compiler reads with
  the words of the operator keeps the sign. `a is running` is a test
  of an application, `a is in b` is `b contains a`, and
  `a is front window` is no comparison with `front`. The words are
  `back`, `contained`, `equal`, `equals`, `front`, `greater`, `in`,
  `less`, `not`, `or`, `running`, `than` and `to`.
* A left side whose last word starts a longer word of a dictionary
  with the first word of the operator keeps the sign.
* Each side has the parentheses that the sign gives it.

**The word `the`:** The compiler takes it before every kind of
expression, in every place of a statement, and it changes nothing of
the code, but in these places. There the tool does not print it:

* after a minus sign: `-the x` does not compile;
* where the source has one term: an index, a key, an end of a range,
  the value after `not`. `item the y of x` is `item (the y of x)`;
* before `get`: `the get x` does not compile;
* before a word alone that a command gets. With
  `use application "Finder"`, the compiler sends `count folder` to the
  Finder with a `tell` block of its own
  ([4.7](#47-tell-blocks-that-the-compiler-adds)), and it does not do
  so for `count the folder`.

The word before an owner goes before the whole: `x's the name` is
printed `the x's name`.

Two checks say that these rules are enough. The first one is about
the sources that people write. The compiler was asked for 8,692
sources with these forms in many statements, alone and in blocks for
the Finder and System Events. 4 of them do not compile. The printed
text of each of the 8,688 others compiles to the same file as the
source.

The second check is about a file made by hand. For each of the 627
probes and of 109 fixtures, the tool prints the source 19 times, each
time with one form, or one group of forms, given to every expression
of the code. The compiler reads each printed text as the same script
as the text with no form ([10.6](#106-tests)).

What the tool still prints in the form of the code, from an editable
script too:

| The author wrote                        | The tool prints                     |
|-----------------------------------------|-------------------------------------|
| parentheses that the code does not need | no parentheses                      |
| a line that goes on, with `¬`           | one line                            |
| `count of x`                            | `count x`                           |
| `items 1 through 2 of x`                | `items 1 thru 2 of x`               |
| `window in front of window 2`           | `window before window 2`            |
| `every file of x where its name is "a"` | `every file of x whose name is "a"` |
| `f(1) of x`                             | `x's f(1)`                          |
| `my name of x`, `x's (item y)`          | `name of my x`, `x's item y`        |
| `not the x`                             | `not x`                             |
| `its name`, in the test of a filter     | `name`                              |

The compiler itself writes one comment. For `it's name`, it stores
`its name` and the comment `-- Grammar Police`, in the middle of the
line. The tool prints this comment on a line of its own, before the
statement.

### 7.3 What is known to differ from Apple's tools

#### Dates, texts and numbers

* **Dates:** The tool prints a date in the form that Apple's tools use
  with the settings of the United States:
  `date "Tuesday, February 3, 1970 at 12:00:00 AM"`. The character
  before `AM` or `PM` is a narrow no-break space (U+202F), as Apple
  prints it. The compiler reads the text of a date with the formats of
  the user's settings, so no text means the same date on every Mac. A
  Mac with other settings refuses this text. It does not read it as
  another day. `osadecompile` prints a date with the settings of the
  Mac.
* **Dates that have no text:** The tool prints a date before year 1 as
  raw data, with its 8 bytes in reverse order:
  `«data ldt 8091AE02F2FFFFFF»` is 31 December of 1 BC. The compiler
  makes the same date from this data. `osadecompile` prints such a year
  with no era (`Friday, December 31, 1`), and the compiler reads that
  text as a day of year 1 AD. The tool also prints a date that is more
  than 5.8 million years away as raw data. `osadecompile` prints
  `date ""` for such a date. These are the first date and the last date
  that have a text, with their number of seconds since 1904
  ([1.5](#15-lists-records-and-blocks)):

  ```
   Saturday, January 1, 1 at 12:00:00 AM               -60052924800
   Monday, December 19, 5828963 at 2:00:00 PM       183884251730400
  ```
* **Tabs and line ends:** The tool prints a tab or a line end inside a
  string as `\t` or `\n`. Apple's tools print the character itself,
  unless Script Editor is set to escape these characters.
* **Real numbers:** The tool prints a real number with all the digits
  that are needed to read back the same number. Apple's tools show
  about twelve digits, which can be another number: `3.14159265359` for
  pi, where the tool prints `3.141592653589793`. For the rest, the tool
  writes a real number as Apple's tools write it. From 0.01 to
  9999.99…, the number is plain: `1.0`, `100.0`, `0.25`. Outside this
  range, it has an exponent: `1.0E+4`, `1.2345678E+4`, `1.0E-3`.
* **Zero with a sign:** The tool prints `-0.0` as the file has it
  ([7.4](#74-how-the-source-must-be-written)). Apple's tools print
  `0.0`, which is another number in the file.

#### Words and raw codes

* **Words that do not compile back:** Some words that Apple's tools
  print do not compile back to the code that they were printed for. The
  tool prints the raw code in these places. For example, outside a
  `tell` block, the tool prints `«class pALL» of x`. `osadecompile`
  prints `properties of x` there, and the compiler reads that text as
  `every property of x`. The tool does the same for the words of old
  suites, like `row` or `USB`, and for the prepositions (`«class abou»`,
  not `about`).
* **A class with the word of a property:** `osadecompile` prints
  `set a to «class pnam»` as `set a to name`, and the compiler reads
  that text as the name of the target. It prints `x as «class pnam»` as
  `x as name`, which does not compile. The tool keeps the code where a
  class stands: as a value, after `as`, and as the class of items
  ([6.2](#62-a-word-that-names-a-property)). It does the same for
  `«class STXT»` as a value: `osadecompile` prints `styled text`, and
  the compiler reads that text as `every styled text`. Inside a `tell`
  block the rule is the same. In a block for the Finder, the tool prints
  `«class kind»`: the word `kind` names a property there. In a block for
  Safari, it prints `«class tab »`: the word `tab` names a class of
  Safari there, which has another code. `osadecompile` prints the word
  in both cases.
* **A code with a control byte:** `osadecompile` prints the byte itself
  between the chevrons, and the compiler reads it. The tool prints the
  code in hexadecimal, `«constant pSEL0x00ce0003»`: a reader sees every
  byte, and the text does not compile. A note says so
  ([1.6](#16-identifiers)).
* **A class in a form that refuses its word:** `osadecompile` prints
  `text id 5 of x`, `some styled text of x` and `reference 2 of x`,
  and the compiler refuses these lines. The words `text` and
  `reference` are keywords, and `styled text` is the name of a plural:
  the grammar takes them only in some forms of a reference
  ([6.2](#62-a-word-that-names-a-property)). The tool keeps the code
  of the class in the other forms: `«class ctxt» id 5 of x`. It does
  the same in every place for the classes `«class kMsg»` and
  `«class kknd»`, which `osadecompile` prints as `key` and `key kind`:
  these two words are properties.
* **A word that an application reads in another way:** Inside a `tell`
  block, `osadecompile` prints the word that it finds for a code, and
  the compiler does not always read this word as the same code
  ([6.2](#62-a-word-that-names-a-property)). In a block for Finder, it
  prints `desktop 1 of x` and `x as desktop` for the class
  `«class desk»`, `desktop-object 1 of x` for `«class cdsk»`,
  `ICN# 1 of x` for `«class ICN#»` and `every property of x` for every
  `«class prop»` of x. In a block for System Events, it prints
  `user id 5 of x` for `«class uacc» id 5 of x`, `POSIX path of x` for
  `«class psxp» of x`, `menu 1 of x` for `«class cmnu» 1 of x` and
  `text` for `«constant savfctxt»`. The compiler refuses these lines,
  or it compiles them to another code. The tool keeps the codes. In a
  block for Safari, `osadecompile` prints `tab` for the global `tab`,
  which is a class there: the tool prints `«property tab »`.
* **An enumerator with `****` for its enumeration:** `osadecompile`
  prints `yes` for `«constant ****yes »`, and the compiler reads that
  word as `«constant savoyes »`. With any other code in the first
  half, `osadecompile` keeps the raw form. The tool keeps it in both
  cases ([6.2](#62-a-word-that-names-a-property)).
* **An application that is not installed:** In a `tell` block for an
  application that the Mac does not have, `osadecompile` prints
  `properties of x` for `«class pALL» of x`, and the compiler reads
  that word as every `property` there. The tool keeps the code
  ([6.1](#61-where-a-word-is-known)). For a variable named `type` or
  `rectangle`, `osadecompile` prints the name alone. That text is the
  variable on this Mac, and on a Mac with the application it can be a
  class. The tool prints `|type|`.
* **A property with the name of its class:** For the property
  `large 4 bit icon` of Finder, `osadecompile` prints `icl4 of x`: the
  class with the same code is named `icl4`. The two lines compile to
  the same code. The tool prints the name of the property.
* **A variable with a code that has no word:** The tool prints
  `«property desk»`. `osadecompile` prints `«class desk»`, and the
  compiler reads that text as a constant, not as the variable.
* **A constant in the place of a name:** For `on f(«class quot»)`,
  `osadecompile` prints `on f(quote)`, and the compiler then makes a
  variable. The tool keeps the code.
* **The variable `return`:** `osadecompile` prints `return` for
  `«property ret »`. For the word, the compiler does not read the
  variable ([4.5](#45-a-variable-that-a-word-names)). The tool keeps
  the code where the variable was read. The rule is the same for the
  global `return`. As an end of a range, the word and the raw form
  compile to two codes too: `text 1 thru return of x` has one more
  `Pop` than `text 1 thru «property ret » of x`
  ([4.8](#48-forms-that-use-dup-gcswap-and-pop)). `osadecompile` also
  prints `seconds` for the global
  `«property scnd»`, and the compiler reads that word as the class.
* **The second code of a word:** `osadecompile` prints
  `desktop pictures folder of x` for `«class dtpQ» of x`, and `light`
  for `«constant dystlite»`. The compiler reads each word as its first
  code ([6.2](#62-a-word-that-names-a-property)). The tool keeps the
  second code. It also keeps the code of an enumerator whose word is a
  property inside the block: `osadecompile` prints `creation date` for
  `«constant sortascd»` in a block for Finder.
* **A property without a word:** The tool prints a property of the
  target that has no word as `«property sdsk»`. `osadecompile` prints
  `«class sdsk»`, and the compiler reads that text as the class. With a
  container, the two forms compile to the same code. There the tool
  prints `«class sdsk» of x`, as Apple's tools do.
* **A property with the code of `text`:** The name of the class `text`
  is also its plural, so the compiler reads `text of x` as
  `every text of x` ([7.2](#72-what-a-compiled-script-does-not-keep)).
  A property can have the code of that class. The tool prints it as
  `«property ctxt» of x`. `osadecompile` prints `text of x`. Before a
  constant, `osadecompile` prints `text of "abc"` for this property,
  and the compiler stores that text as a reference with no code
  ([6.2](#62-a-word-that-names-a-property)).
* **A stored reference with the class `styled text`:** The source
  `«class STXT» of "abc"` is stored as a reference
  ([1.5](#15-lists-records-and-blocks)). `osadecompile` prints
  `styled text of "abc"`, and the compiler reads that text as every
  styled text of `"abc"`, which is code. The tool keeps the code of the
  class. `international text` is the same.
* **The name of a class of `current application`:** The compiler stores
  `text of current application`, `class of current application` and
  `month of current application` as references
  ([1.5](#15-lists-records-and-blocks)). `osadecompile` prints the word
  alone: `text`, `class`, `month`. The compiler reads the word alone as
  the class. The tool keeps the container.
* **`using terms from`:**
  * Outside the handlers, this block leaves nothing in the compiled
    script, so the tool does not print the block there. It prints the
    statements of the block, with raw codes for the words that the block
    gave.
  * One case is printed with the block: a handler that answers a command
    of an application, like a rule action of Mail. Such a handler
    compiles only inside the block. The event of the handler says
    whether the source named the command by its words or by its code,
    as in `on «event emalcpma» …`. For a code, the tool prints the raw
    form with no block. It does the same when no dictionary has the
    command, or when a label has no word. Only the dictionary of an
    application counts: the innermost bundle around its file is an
    application. A dictionary of an Automator action or of a script
    library, also inside an application, gives no name for
    `using terms from application`: the handler `awake from nib` of an
    action of Remote Desktop is printed as `on «event appSawFN» …`.
  * A second case is printed with the block: a command of a scripting
    addition, in a script that has a `use` line and no
    `use scripting additions`. There the word of the command compiles
    only inside `using terms from scripting additions`: the compiler
    refuses it in a `tell` block, and it refuses
    `tell scripting additions`. The event of a command says how the
    source named it ([1.6](#16-identifiers)):

    ```
     display dialog "x"        event("syso","dlog","askr",0,"TEXT",0)
     «event sysodlog» "x"      event("syso","dlog","****",0,"****",0x9000)
    ```

    So a command stored the first way, where no block of the code
    gives its word, proves a block around what holds it. The tool
    prints the block around the handler, or around the statements of
    the script. For a script object that a handler defines, the block
    is around that handler. The source can have one block around more
    than that: the file is the same.
  * The compiler keeps one form of an event for the whole script: the
    form of the first command in the source. So in such a script a
    command stored the second way keeps its code. Its word would make
    the other form, where the command is the first one.
  * A class or a property of a scripting addition leaves no such
    proof: `button returned of x` and `«class bhit» of x` are the same
    code. Outside a block the tool prints the code, which compiles
    everywhere.
  * A block that is a statement of `on run` leaves its mark in the
    code, and the same block among the statements of a script leaves
    none. So a run handler with such a mark is printed with its
    `on run` line.
  * Inside a handler, the block leaves its application at the place
    where it starts, and nothing at the place where it ends. The tool
    prints the block from its start to the end of the enclosing block.
    This text compiles to the same script.

#### Names and declarations

* **A name that starts a keyword:** Some keywords have two words, like
  `out of` or `apart from`. When a name is the first word of such a
  keyword, and the second word follows the name, the tool prints the
  name between bars: `display dialog |start| with icon 1`, `|out| of x`,
  `repeat with |apart| from 1 to 2`. The same holds in the first line of
  a handler (`on lab2 from |contained| by y`, `on |out| of x by y`), in
  a call with labels (`lab4 of |info| for x`) and in an `on error` line
  (`on error |aside| from f`). `osadecompile` prints the name without
  bars, and the compiler then reads the keyword.
  [7.4](#74-how-the-source-must-be-written) lists these keywords.
* **A name that needs bars:** `osadecompile` also prints a few names
  without the bars that they need: `set relative to 1`,
  `set volume to 1`. These lines do not compile: `relative to` is one
  word of the language, and `set volume` is a command. The tool prints
  `|relative|` and `|volume|`.
* **A word that is read with the word before it:** `osadecompile`
  prints `set y to nearest`, `return key of x`, `on styles()` and
  `script code`. The compiler reads `to nearest`, `return key`,
  `on styles` and `script code` as one word each. The tool reads each
  line again as the lexer reads it, and it prints `set y to |nearest|`,
  `return «class kMsg» of x`, `on |styles|()` and `script |code|`
  ([6.2](#62-a-word-that-names-a-property)).
* **A name that is a label of its command:** In the arguments of a
  command, the compiler reads a label of that command wherever it finds
  the word. So Apple's tools print a variable that has the name of a
  label between bars there, and only there:
  `display dialog "a" buttons |buttons| of s`, and
  `set z to buttons of s`. The tool does the same. In a call inside
  the arguments, the labels are those of that call:
  `display dialog "a" buttons f(buttons)`,
  `display dialog (display alert |buttons|)`.
* **A name with a capital letter between bars:** Apple's tools print
  each name as the stored source has it. The tool prints the name that
  the code has ([1.6](#16-identifiers)). In one handler, the compiler
  takes `Hand` after `|Hand|` for the same name: Apple's tools print
  `my Hand("y")`, and the tool prints `my |Hand|("y")`, the handler
  that the call runs. When a file stores the two names `Foo` and
  `|Foo|`, the tool prints the first one in lower case: `foo`.
* **`local` lines:** The tool prints a `local` line where the name
  needs one ([2.4](#24-names-four-ways-to-reach-a-value)), and where
  the table of the variables needs one. A name that no instruction
  uses, or one that is not at the place of its first use, was in a
  `local` line. The tool then prints one line at the start of the
  handler, with the names of the table in their order. It stops before
  the last names that are at the place of their first use. The compiler
  was asked: this line makes the same table, also with a parameter, the
  variable of a `repeat` or a name of `on error` in it. The line of the
  source can be in another place, and it can have fewer names. Apple's
  tools print the line of the author, which a run-only file does not
  keep. The name of a script object that a statement defines accepts no
  line: when it is in the way, the tool prints the line that the names
  need, and the table can be in another order.
* **`global` lines:** The tool prints a `global` line outside the
  handlers only where the line changes the compiled script: the table
  of a script object then has the link to the table of the enclosing
  script. A handler that finds the name through that line has no
  `global` line of its own for it. Every other handler that uses a
  global has its own line. For a script object that is defined in a
  handler, the line is in the place that the classes of the functions
  give. [4.6](#46-function-class-and-the-global-line) explains both
  cases.

#### Statements and blocks

* **`get`:** The tool prints `get` only where it changes the code
  ([4.9](#49-where-the-compiler-reads-a-reference)).
  `f(get item 1 of x)` keeps its `get`. `{get item 1 of x}` and a
  statement `get x` do not. The statement keeps its `get` when the
  file keeps its source. `set value of x to get name of s` keeps its
  `get`, and `set y to get name of s` does not.
* **A value after a label:** After a label of a command, the compiler
  does not read `get x` or `a reference to x` as a value: "Expected
  expression but found “get”". So the tool prints
  `display dialog "a" buttons (get name of s)`. A value that has a
  label of its command is in parentheses too:
  `offset of "a" in (name of x)`, `error "a" number (number of s)`,
  `set volume output volume (output volume of s)`. Without them the
  compiler reads the word as the label: "The of parameter is specified
  more than once." What is in parentheses, in braces, in a text or
  between bars is not read as a label. Apple's tools print the
  parentheses of the author, which the file does not keep.
* **Labeled arguments:** The compiler keeps the labeled arguments of a
  call to a handler in the order of the source, and the tool prints
  them in that order
  ([7.4](#74-how-the-source-must-be-written)). Apple's tools print the
  prepositions first, then `with`, `without` and `given`:
  `shout of 1 to 2 with loud` for `shout of 1 with loud to 2`. That
  text compiles to another order of the labels in the file, and the
  values are worked out in another order. After `with`, the compiler
  reads a comma as the start of one more label. So
  `{shout of 1 with loud, whisper to 2}` is a list of one call, which
  the tool prints as `{(shout of 1 with loud and whisper to 2)}`.
* **An empty last line:** When the last line of a block is an empty line
  or a comment, the compiler writes code for that line (`GetResult`).
  The tool prints there what the file keeps: the comment, the empty
  line, or both. When the file keeps nothing, it prints an empty line.
* **`using terms from` in a handler:** The code says where such a block
  starts, and most often not where it ends ([4.1](#41-blocks)).
  * The tool ends the block where the file says, when the file keeps
    its source.
  * If not, the tool ends the block at its last line when that line is
    an empty line or a comment, and a statement follows the block: the
    code has that line.
  * In every other case the tool ends the block with the block around
    it. The statements after the block are then printed inside it, with
    the words that are known there. The source compiles to the same
    code.
* **`use` lines:** The compiler adds a `tell` block around a command
  whose word comes from a `use` line
  ([4.7](#47-tell-blocks-that-the-compiler-adds)). The tool prints the
  command alone, and the compiler adds the block again. When the word
  is not known, as for a script library that the tool did not learn,
  the tool prints the block, and it reports each form that is not the
  source. The tool also prints the containers that the compiler adds
  for a `use application` line. With `use application "X"`, the
  printed source compiles to the same data. With
  `use application id "…"`, the compiler takes the text of each added
  container from the `use` line, so the file stores this text once.
  The printed source has the text in each place, and it compiles to a
  file that stores the text once more.
* **What a `use` line still loses:**
  * `property parent : script "Tools"` and
    `property p : script "Tools"` store a copy of the library
    ([2.1](#21-tables)). The tool prints the copy as a script object,
    and this source compiles to another file: no library is loaded.
  * One of the five commands that get a `tell current application`
    block ([4.7](#47-tell-blocks-that-the-compiler-adds)), written with
    its code in a script with `use scripting additions`, is printed
    with its word. The compiler then adds a block that the file does
    not have.
  * A command of the language after the name of a library,
    `tools's (count {1, 2})`, is printed alone. The value is the same,
    and the code is not.
  * A script object that a handler defines keeps its own source in a
    run-only file. There the tool prints `on run` … `end run` for its
    statements, and a `using terms from` block around a handler of the
    script, not inside the object. The code is the same, and this
    stored source is not.

#### Parentheses

The tool prints the parentheses that Apple's tools print. So Apple's
tools print the source of the tool unchanged. Apple's tools write some
parentheses that the compiler does not need:

| Where                                                           | Example                                           |
|-----------------------------------------------------------------|---------------------------------------------------|
| a reference beside `+`, `-`, `*`, `/`, `div`, `mod` or `^`      | `(name of x) + 1`, `(my size()) * 2`              |
| a call to a handler on the right of `*`, `/`, `div`, `mod`, `^` | `2 * (size())`                                    |
| a power on the right of `*`, `/`, `div`, `mod`, `^`             | `2 * (a ^ b)`, `a ^ (b ^ c)`                      |
| a coercion beside `contains`, `starts with` or `ends with`      | `a contains (b as text)`                          |
| an end of a range that is not one term                          | `items i thru (count of x)`                       |
| an argument after a colon that is not one term                  | `x's setValue:(missing value) forKey:(name of y)` |

* **A reference:** Here, a reference is an expression that names
  something inside something else, or a call to another object:
  `name of x`, `item 1 of x`, `item 1`, `window id 7`, `x's size()`,
  `my size()`, `application "Finder"`, `script "Tools"`. `name`,
  `every item` and `items 1 thru 2`, with no container, are not
  references: Apple's tools print them with no parentheses.
* **One term:** A name, a number, a text and a list are one term.
* **The other operators:** Beside the other operators, Apple's tools
  print a reference with no parentheses: `name of x & "!"`,
  `y = item 1 of x`. Beside `=` and `<`, they print a coercion with no
  parentheses: `a = b as text`.
* **The levels of Apple's printer:** The printer of Apple's tools has
  its own table of levels, which was read in the framework: `=` 90,
  `<` 100, `as` 110, `contains` 120, `&` 130. For `as`, this is not the
  order of the compiler ([7.4](#74-how-the-source-must-be-written)):
  the compiler reads `a contains b as text` as
  `a contains (b as text)`. Apple's printer then writes these
  parentheses, because its `as` is below `contains`.

#### Calls and handlers with colons

A method of an Objective-C object has one `_` in its name for each
argument. The source can write such a name with colons.

* **A handler:** For a handler whose name has one `_` for each
  parameter ([2.2](#22-a-function)), Apple's tools always print the
  form with colons, and the tool does the same:
  `on tableView:tv row:r`, not `on tableView_row_(tv, r)`. The last
  line has every part of the name: `end tableView:row:`.
* **A call:** The tool prints a call with colons when the call has a
  written target, and one argument for each `_` of the name:
  `d's setValue:1 forKey:"k"`, `my helper:x withOther:1`. In every
  other case, it prints the name with its `_`:
  `current application's NSString's stringWithFormat_("%@ %@", x, y)`.
  For `its stringWithString:x` in a `tell` block, the tool prints
  `stringWithString_(x)`: the two compile to the same data.
* **Parentheses:** Apple's tools put each argument that is not one term
  in parentheses: `a's insertObject:(name of x) atIndex:(x + 1)`. A
  call with colons has no parentheses as a whole statement, and as the
  value of `set` and of `return`. In every other place it has
  parentheses. In the statements of a `repeat with` loop, Apple's tools
  put every call with colons in parentheses: `(a's addObject:x)`. The
  tool writes the same parentheses.
* **Bars:** Before a colon, a part of the name that is a word of the
  language needs bars, as in every other place: `|error|:`, `|count|:`.
* **A name stored with a capital letter:** The compiler writes the name
  of the form with colons in lower case in the file. A name that the
  file stores with a capital letter is another name
  ([1.6](#16-identifiers)): the tool prints it between bars, with its
  `_` and with parentheses: `on |Do_this_|(x)`.

#### Comments and empty lines

* **Empty lines between declarations:** Among statements, the tool
  prints the empty lines as the file keeps them. Among the declarations
  of a script, or of a script object, it does so too when it prints
  them in the order of the source: every empty line of the source, and
  no other.
* **Declarations in another order:** The tool prints the statements of
  a script after its handlers, and its `use` lines first, wherever the
  author wrote them. It also adds a `global` line that the code needs.
  The script, or the script object, then does not have the layout of
  its source. The tool prints one empty line between two declarations
  by itself, as it does for a run-only script: between two handlers,
  two script objects, or two blocks of properties. An empty line of
  the file adds none there. It only sets apart two lines that the tool
  would print together: two properties, or a comment and the handler
  after it.
* **Empty lines that end the file:** The tool does not print them.
* **A line that the tool does not print:** The comment of a `global` or
  `local` line that the tool leaves out is printed on a line of its
  own, before what follows. So is a comment on the first line of a
  `using terms from` block that is around a handler: among declarations
  the block has no code, and the tool does not print it.
* **Statements before a handler:** The tool prints the statements of a
  script after its handlers. A comment before a statement stays with
  that statement.
* **Tabs:** A tab in a comment is printed as four spaces.

### 7.4 How the source must be written

The compiler does not read every text as a reader expects. This
subsection gives the rules that a printed source must respect to
compile back to the same script. The tool respects them.

#### The order of the operators

The order of the operators was measured with the compiler. For each
pair of operators, `a OP1 b OP2 c` was compiled with no parentheses, and
with parentheses on each side. Then the code of the three was compared.
The compiler applies an operator of a higher level first:

| Level | Operators                                                    |
|-------|--------------------------------------------------------------|
| 1     | `or`                                                         |
| 2     | `and`                                                        |
| 3     | `not`                                                        |
| 4     | `=` `≠` `<` `>` `≤` `≥` `starts with` `ends with` `contains` |
| 5     | `as`                                                         |
| 6     | `&`                                                          |
| 7     | `+` `-`                                                      |
| 8     | `*` `/` `div` `mod`                                          |
| 9     | `^`                                                          |
| 10    | the minus sign of `-x`                                       |
| 11    | `of`                                                         |

* **Comparisons:** The compiler has three levels of comparison. `=` is
  the lowest and `contains` is the highest: `a = b < c` is
  `a = (b < c)`. Two comparisons of the same level do not compile one
  after the other: `a = b = c`. The tool prints a comparison inside
  another one in parentheses: `(a = b) = c`.
* **`^`:** The compiler reads `a ^ b ^ c` from the right, as
  `a ^ (b ^ c)`. It reads the other operators from the left:
  `a - b - c` is `(a - b) - c`.
* **`not`:** `not a = b` is `not (a = b)`, and `not a and b` is
  `(not a) and b`. The tool prints the operand of `not` as one term:
  `not (a = b)`.
* **`as`:** `a = b as text` is `a = (b as text)`, and `a & b as text` is
  `(a & b) as text`. The type after `as` is one term: what follows it is
  never a part of the type.
* **The minus sign:** A minus sign compiles only before a name or a
  number: `-item 3 of x` and `-f(x)` do not compile. So the tool prints
  `-(item 3 of x)`. `-a ^ b` is `(-a) ^ b`. Two minus signs start a
  comment: the opposite of `-5` is written `-(-5)`.

#### `whose`, `a reference to` and `of`

**`a reference to`:** This form takes all that follows it:
`a reference to x + y` is a reference to the sum. So it has no
parentheses only where a value ends: `{a reference to x, y}`, but
`(a reference to x) + y`.

**`whose`:** The test takes all that follows it. So with an operator,
the whole has parentheses: `(every item of x whose n = 1) as text`. The
direct parameter of a command has them too:
`count (every file whose size > 9)`. As the container of something, the
whole needs parentheses. Without them, the compiler makes another tree:
a filter on the whole reference.

```
 name of (every file whose n = 1)     the name of each file that passes
 name of every file whose n = 1       a filter on `name of every file`
```

**`of`:** What selects one object is one term: the index in
`item 3 of x`, the name in `window "a" of x`, the key in
`window id 7 of x`. A name, a number or a text is written as it is.
Every other expression needs parentheses, because `of` would split it.
The compiler reads `item item i of order of names` as
`item (item i of (order of names))`.

```
 item (item i of order) of names
 window (name of w) of x
 item (i + 1) of x
 item -1 of x
```

A property of the target, written as its word alone, is one term too:
`item length of x`. Each end of a range is also one term:
`items (i + 1) thru (count of x)`.

#### The arguments of a command

* **A call inside an expression:** The tool prints a call to a command
  with no parentheses as a whole statement, and as the value of `set`
  and of `return`. In every other place, the call has parentheses:
  `{(count y), 1}`.
* **A coercion:** A coercion that is given to a command needs
  parentheses. Without them, the compiler reads `as` as a parameter of
  the command, or as a coercion of the result of the command:
  `do shell script (x as text)`, `write x to (f as alias)`.
* **A tight-binding function:** After the word of most commands, the
  compiler reads a whole expression as the direct parameter:
  `do shell script a & b` gives `a & b` to the command. A dictionary
  can mark a command as a tight-binding function
  ([1.6](#16-identifiers)). After the word of such a command, the
  compiler reads one term, and it stops at the first operator. So an
  operation is the direct parameter only in parentheses, and the tool
  prints them: `ASCII character (a + 1)`. The list below gives the
  details.
* **A label with a word:** A label is written like a preposition, as in
  `write x to f`, only when its command gives it that word. The word
  that another command has for the same code is not used. After a
  command with no word, `as text` or `name v` would be read as
  something else.
* **A label with no word:** Such a label can only be written after
  `given`, with a colon, and these arguments come last. After `given`
  and after `with`, a label is the word of its code, like any property,
  or its raw form.
* **`with` and `without`:** `given «class flag»:true` is
  `with «class flag»`. The tool prints `with` for `true` and `without`
  for `false`. It joins the labels that follow each other with the same
  value: `with a and b without c`.
* **`get` and `set`:** These two words are statements of the language,
  with their own instructions. An event with the code of one of them
  can only be written raw: `«event coregetd» 1`,
  `«event coresetd» x given «class data»:2`.

```applescript
«event abcdefgh» 2 given «class kfil»:v, name:v
«event abcdefgh» with «class flag» without «class nope»
```

**What a tight-binding function reads:** Each line was compiled with no
parentheses, and with parentheses in each of the two places. Then the
code of the three was compared:

```
 ASCII character a + 1          (ASCII character a) + 1
 ASCII number a & b             (ASCII number a) & b
 ASCII character a as integer   (ASCII character a) as integer
 ASCII character a = b          (ASCII character a) = b
 ASCII character -a ^ 2         (ASCII character -a) ^ 2
 ASCII character not a and b    (ASCII character not a) and b
 ASCII character not a = b      ASCII character (not a = b)
 ASCII character item 1 of x    ASCII character (item 1 of x)
 ASCII character x's item 1     ASCII character (x's item 1)
 ASCII character f(a + 1)       ASCII character (f(a + 1))
 round a + 2                    round (a + 2): `round` has no mark
```

* **What is one term:** A name, a number, a text, a list, a minus sign
  before a name or a number, a whole reference with its `of` and its
  `'s`, and a call to a handler. The tool prints these with no
  parentheses. It prints every operation in parentheses, also `not`
  and `as`.
* **The call in an operation:** The call with its parameter is one
  term of the operation around it. The tool prints the call in
  parentheses there, as it does for every command:
  `(ASCII character a) + 1`.
* **Where the mark is:** The mark is one bit of an `aete` resource. An
  `.sdef` file has no attribute for it. So only a dictionary that the
  compiler reads as an `aete` resource can have it, as Standard
  Additions ([6.5](#65-plural-names)). The mark is not in the
  terminology files of the tool, which are made from `.sdef` files.
* **Standard Additions:** Nine commands have the mark in
  `StandardAdditions.rsrc`. Three have a direct parameter:
  `ASCII character`, `ASCII number` and `get eof`. Six have no
  parameter, so nothing is read after their word: `current date`,
  `list disks`, `scripting components`, `get volume settings`,
  `system info` and `time to GMT`.
* **The code of the command:** The rule belongs to the word. The
  compiler reads a whole expression after the code:
  `«event sysontoc» a + 1` is the character of the sum. The event of
  that line has no mark ([1.6](#16-identifiers)), and the tool prints
  the word of the command for it. So the tool does not read the mark
  in the event alone. It also has a list of the three commands of
  Standard Additions. With the word, it prints the parentheses:
  `ASCII character (a + 1)`. With the code, it prints none.
* **Another dictionary:** For a command that is not in this list, the
  tool knows the mark from the event only. A mark that was added by
  hand gives parentheses that the source did not need. They do not
  change the code.

#### Handlers with labeled parameters

A call to a handler with labels starts with the direct parameter,
after `of`. The other parts come in the order of the file. The compiler
keeps the order of the source there, and the code works the values out
in that order:

```
 name of direct  above 1  with a and b  under 2  without c  given d:1, e:false
      └ direct ┘ └ a preposition, or names with `true` or `false` ┘ └ any value ┘
```

The language has one rule for the order: nothing comes after the
`given` part. The compiler was asked for 24 orders of prepositions,
`with`, `without` and `given`. It refuses a preposition or a `with`
after `given` ("A to:2 can’t go after this f()."), and it takes every
other order. `given loud:true` and `with loud` are stored the same. So
the tool starts the `given` part at the first value that is neither
`true` nor `false` and has no preposition, and it writes a `true` or a
`false` after that value in the same part:

```
 loud, to            shout of 1 with loud to 2
 to, loud            shout of 1 to 2 with loud
 mid, loud           shout of 1 given mid:f(), loud:true
 loud, mid           shout of 1 with loud given mid:f()
```

Before this rule the tool printed the prepositions first, then `with`,
`without` and `given`, as Apple's tools do. Nine of the 19 orders that
compile then compiled back to another file. Now each one compiles back
to the same file. A preposition after the `given` part has no source:
the tool writes it before that part.

The first line of the handler has one order:
`on name of direct above x given flag:f`. A parameter with no label,
beside labeled ones, is the direct parameter. A value that is an
operation has parentheses, so that it cannot be read as a part of the
next label: `spread of (a & "!") by (x + 1)`. A call with labels names
no target: for a handler of another object, the source has a `tell`
block around the call.

A label is a code or a name of the script:

```
 polish to x                   'to  '    a preposition
 describe given size:n         'ptsz'    a word of the language
 display dialog m buttons b    'btns'    a parameter of a command
 describe given flag:f         "flag"    a name of the script
```

A label that is a preposition is written before its value. Every other
label comes after `with`, `without` or `given`. The prepositions are
words of the language itself:

| Code     | Word         | Code     | Word         | Code     | Word      |
|----------|--------------|----------|--------------|----------|-----------|
| `'abou'` | `about`      | `'bsid'` | `beside`     | `'onto'` | `onto`    |
| `'abve'` | `above`      | `'btwn'` | `between`    | `'outo'` | `out of`  |
| `'agst'` | `against`    | `'by  '` | `by`         | `'over'` | `over`    |
| `'aprt'` | `apart from` | `'for '` | `for`        | `'snce'` | `since`   |
| `'arnd'` | `around`     | `'from'` | `from`       | `'thgh'` | `through` |
| `'asdf'` | `aside from` | `'isto'` | `instead of` | `'thru'` | `thru`    |
| `'at  '` | `at`         | `'into'` | `into`       | `'to  '` | `to`      |
| `'belw'` | `below`      | `'on  '` | `on`         | `'undr'` | `under`   |
| `'bnth'` | `beneath`    |          |              |          |           |

#### Names and bars

* **A plain name:** A name with no bars has only letters, digits and
  `_`, and it does not start with a digit. The letters and the digits
  are those of ASCII: the compiler refuses `set été to 1` (error
  -2741). Every other name is written between bars: `|my name|`,
  `|été|`. Between bars, a bar and a backslash are written after a
  backslash: `|a\|b|`, `|a\\b|`.
* **Capital letters:** A name keeps the capital letters that it has
  where it is first written.
* **Words that need bars:** A word that the language or Standard
  Additions gives a meaning cannot be a name without bars: `|count|`,
  `|name|`, `|null|`. The case of the letters does not matter:
  `|Count|`. The list of these words comes from the compiler
  ([10.8](#108-built-in-terminology)). It also has parts of words: the
  endings of ordinals `st`, `nd`, `rd` and `th` (`1st`), the first word
  of `relative to`, and the second word of `set volume`. The tool
  prints these bars also in a script that does not load the scripting
  additions: bars compile everywhere.
* **Between bars, a word is a name:** `|name|` is a name of the script,
  not the word `name`. So `property |name| : 1` is not the property
  `name`, and `{|name|:1}` is not `{name:1}`.
* **A word of an application:** Such a word needs bars only inside a
  `tell` block of that application: `set |tabs| to 1` inside
  `tell application "Safari"`, and `set tabs to 1` outside. The plural
  name of a value type is such a word: `|points|`
  ([6.5](#65-plural-names)).
* **A name after another word:** A plain name needs bars where it makes
  a longer word with the word before it: `set y to |nearest|`,
  `on |styles|()`, and `if not |arranged| then` inside a block for
  Finder. In every other place the name has no bars: `return nearest`
  ([6.2](#62-a-word-that-names-a-property)).
* **A name with a capital letter:** For such a name, the name with bars
  and the name without bars are two names for the system: `Subject` and
  `|Subject|` ([1.6](#16-identifiers)). So the tool prints a name that
  the file stores with a capital letter between bars in the whole
  script: `set |Foo| to 1`, `on |Hand|()`, `{|Rec|:1}`,
  `given |Label|:x`. And when another name with a capital letter needs
  bars in one place, the tool prints it with bars in the whole script.
* **Keywords of two words:** The first word of the keywords below is a
  plain name when it stands alone. It needs bars only before the second
  word: `display dialog |start| with icon 1`. The first word of the
  other keywords of two words always needs bars: `equal`, `back`,
  `relative`. Only a name gets bars: the last word of a term, as in
  `arrow at start`, is not a name.

| First word                                   | Second word       |
|----------------------------------------------|-------------------|
| `apart`, `aside`                             | `from`            |
| `begin`, `begins`, `start`, `starts`, `ends` | `with`            |
| `come`, `comes`                              | `after`, `before` |
| `contained`                                  | `by`              |
| `info`                                       | `for`             |
| `instead`, `out`                             | `of`              |

`info for` is a command of Standard Additions.

#### Escapes in a text

In a text between quotes, the tool writes five escapes: `\\`, `\"`,
`\n`, `\r` and `\t`. AppleScript has no escape for a character that is
given by its number, like `\u`. So the tool writes every other character
as it is. For a character that hides text, it writes `character id`
([5.7](#57-characters-that-hide-text)).

#### Numbers in the source

* **A real number:** A real number is written with a decimal point:
  `100.0`. Without the point, the compiler reads an integer.
* **Zero:** The compiler stores `-0.0` as it is written: zero keeps its
  sign.
* **A large integer:** The compiler stores an integer of the source as
  an integer only from -536870911 to 536870911. Outside this range, it
  stores a real number: for `536870912` in the source, the tool prints
  `5.36870912E+8`.
* **A number that is not finite:** No source gives such a number, so a
  compiler never stores one. A file changed by hand can hold one. The
  words `Inf` and `NaN` would be read as the names of two variables. So
  the tool prints a placeholder: `«real: infinity»`,
  `«real: minus infinity»` or `«real: not a number»`.

## 8. Reading a script that you do not trust

A short list of steps. The steps that cost the least come first.

1. **Never run the script to see what it does:** `osadecompile` and
   Script Editor do not run a script, but they cannot open a run-only
   script.
2. **Read the diagnostics first:** `osatool decompile file.scpt` writes
   them on standard error. A few lines there start with `note:`, and
   they only say which script is printed, and how many comments of the
   file are in it. When there is no diagnostic,
   no check of the tool found a problem in what it read. This does not
   say what the script does. It also says nothing about a JXA script,
   which has no code to check. `--strict` turns any diagnostic into an
   error, which is useful in a pipeline.
3. **A handler whose first line is a line of the tool has a warning:**
   The line starts with `-- the jumps of this code` or with
   `-- the values of this code`. It says that the handler can run in
   another order, or with other values, than what is printed. Read the
   listing of that handler, not only its source. Such a handler has no
   comment of the file.
4. **Do not trust comments:** A comment is text that the author of the
   file wrote, and it can say anything
   ([5.8](#58-a-stored-source-that-is-not-the-source)). A note says how
   many comments of the file are printed. `--code-only` leaves them
   out: every line that starts with `--` is then a line of the tool.
5. **Look in the listing for code that the source cannot show:** The
   output of `osatool disassemble --json file.scpt` has `findings`,
   `unreachable` and `hidden_instructions` for such code.
6. **Look for carried scripts:** A note says when the tool opened a
   loader, and when it did not open data. Read both the outer script and
   the inner script: use `--no-unwrap`, then `--unwrap`.
7. **Look for the other scripts:** A bundle, a resource fork and a
   program can hold more scripts than the one that is printed
   ([1.8](#18-what-holds-a-script)). A note names them, and
   `osatool list` prints every name. Read each one with `--script`, or
   all of them with `--all`.
8. **Check the targets:** A `tell application` block is only as reliable
   as its alias and its creator code. The diagnostics of
   [5.5](#55-targets) name the other application.
9. **Do not trust names:** A name is only text that is stored beside a
   number ([2.4](#24-names-four-ways-to-reach-a-value)). What matters is
   which code is called, and with which values.

## 9. Checking a fact yourself

You can check most facts of sections 2 to 4 in one minute:

```sh
cat > a.applescript <<'EOF'
on t()
    global g
    return g
end t
EOF
osacompile -x -o a.scpt a.applescript
osatool disassemble a.scpt
```

Then change one line of the source, compile again, and compare the two
listings, or compare the two files byte for byte. `osacompile` does not
run the script. But it can start an application to read its dictionary,
when the script has a `tell application` block.

This project keeps such small scripts as **probes**, in
`Tests/testdata/probes`. The probes are sections of text files. Each
group of probes has three files:

* one file has the sources;
* one file has each compiled script, as base64 text;
* one file has the source that the tool prints.

For each probe, one test compiles the probe, prints the compiled script,
compiles the printed source, and compares the two compiled files object
by object. So a fact about the compiler is a probe that passes: see
[10.6](#106-tests).

A fact about the system has the name of a function in parentheses. To
check such a fact, load AppleScript.framework in a disassembler
([How the framework was read](#how-the-framework-was-read)), and open
the function with that name.

## 10. Inside the tool

### 10.1 Layout

```
Sources/
  osatool/         the tool: the commands
  OSAToolbox/      the library: its public interface
  Forks/           reader of a resource file, of an AppleDouble file and of a MacBinary file
  FAS/             parser of the file format; reader of a JXA script; the search for a script inside other data
  Model/           function tables of a script
  Bytecode/        opcode table and instruction decoder
  ControlFlow/     where the code leads, what is on its stack, and whether a compiler wrote it
  Decompilation/   bytecode → syntax tree
  Passes/          tree transformations (strings)
  AST/             syntax tree and source printer
  Terminology/     codes → words; the section reader
  Extensions/      helpers on Swift types, MacRoman, the error type
Terminology/       the terminology files, which are data
Templates/         a template for Hex Fiend and a description for Kaitai Struct: the objects of a compiled script
Tests/             one folder for each target, and testdata/
Fuzz/              the libFuzzer targets
Scripts/
```

The folders of `Sources` are listed in the order in which `decompile`
uses them: the command, the library, then the steps from the bytes to
the source text. `Extensions` holds helpers for all of them.

A target is a folder under `Sources`, and a test target is a folder
under `Tests`. `Tests/TestSupport` is not a test: it gives every test
the files of `Tests/testdata`.

```
bytes ─ FAS ─▶ object graph ─ Model ─▶ function tables ─ Bytecode ─▶ instructions
                                                │
                               Decompilation ───┘─▶ AST ─ Passes ─▶ AST ─▶ source text
```

Only `OSAToolbox` has `public` declarations. The targets below it use
the access level `package`. So these targets can change freely, and a
program that uses the library sees one module.

* `OSAToolbox` holds the two functions that do the work:
  `decompile(_:options:)` and `disassemble(_:options:)`. It also runs
  the template for Hex Fiend, for `tree`
  ([10.9](#109-how-tree-works)).
* `osatool` holds the ArgumentParser commands, one file for each
  command. No part of ArgumentParser is linked into a program that uses
  the library.
* The two functions take the bytes of one script. `ScriptContainer`, in
  `Sources/OSAToolbox`, finds the scripts of a file or of a folder
  ([1.8](#18-what-holds-a-script)), and the commands choose one with
  it, or read each of them with `--all`. It is public with what
  [Script Decompiler app](#script-decompiler-app) reads of it.

#### The library

A program that uses the library calls one function, and reads the
result:

| Name                       | What it is                                                                                                                                                                                            |
|----------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `decompile(_:options:)`    | bytes or `Data` → `DecompileResult`                                                                                                                                                                   |
| `disassemble(_:options:)`  | bytes or `Data` → `Disassembly` (`text()`, `json()`)                                                                                                                                                  |
| `DecompileOptions`         | `strict`, `disableEmbeddedUnwrap`, `forceEmbeddedUnwrap`, `limits`, `terminology`, `passes`, `comments`                                                                                               |
| `DecompilePass`            | a pass to run on the tree: `strings`                                                                                                                                                                  |
| `DecompileResult`          | `source` (a `String`), `sourceData` (`Data`, UTF-8), `tokens()`, `readTokens(_:)`, `diagnostics`, `embedded`, `holdsUnopenedScript`, `omitsOuterCode`, `inputIsDataAlone`, `language`, `commentCount` |
| `ScriptLanguage`           | the language of a script: `appleScript`, `javaScript`                                                                                                                                                 |
| `SourceToken`              | one piece of the source text: its `kind`, and its `range` in the bytes of `sourceData`                                                                                                                |
| `DisassembleOptions`       | `strict`, `limits`, `terminology`                                                                                                                                                                     |
| `DisassemblyFunction`      | one handler of a `Disassembly`: its name, its `instructions`, its `findings`                                                                                                                          |
| `DisassemblyInstruction`   | one instruction: its `offset`, `mnemonic`, `byteCount`, `operands` and `annotations`                                                                                                                  |
| `DisassemblyOperand`       | one operand of an instruction: its `kind` (`literalIndex`, `variableIndex`, `branchTarget`, …) and its `value`                                                                                        |
| `DisassemblyFinding`       | a place where the listing can mislead a reader: `offset`, `message`, `kind`                                                                                                                           |
| `Diagnostic`               | a problem the tool recovered from                                                                                                                                                                     |
| `Limits`                   | upper bounds for a damaged or hostile file                                                                                                                                                            |
| `ScriptingTerminology`     | the dictionaries: built in, saved, or learned                                                                                                                                                         |
| `HiddenCharacter`          | a character of a source text that a reader does not see as it is: `read(_:shown:hidden:)`, `count(in:)`, `marked(_:)`                                                                                 |
| `StrictDecompilationError` | thrown in strict mode when the source was made with diagnostics: it has both                                                                                                                          |

The result gives the source in two forms:

* `result.source` is a `String`. Use it to show the source or to search
  it.
* `result.sourceData` is the same text as `Data` in UTF-8. Use it to
  write a file or to compute a hash.

```swift
try result.sourceData.write(to: output)
```

The result also says what each piece of the source is: a keyword, a
command, a text, a comment. A program that shows the source gives a
colour to each kind, and needs no lexer of its own
([10.3](#103-how-decompile-works)):

```swift
result.readTokens { token, text in
    view.append(text, style: theme[token.kind])
}
```

* `readTokens(_:)` gives the tokens one by one, each with its text.
* `tokens()` gives the list of the tokens. A `range` counts bytes of
  UTF-8: `result.sourceData[token.range]`.

An error describes the problem in one line. To show this line, print
`error.localizedDescription`.

The [README][] shows how to add the package to another project. In an
Xcode project, add the folder as a local package and link `OSAToolbox`.
Three things to know:

* The built-in terminology comes with the library. The linker flag of
  the package also puts the section `(__DATA_CONST,__sref)` in the
  program that uses the library. This was tested with `swift build` and
  with `xcodebuild`.
* SwiftPM accepts this flag only for a package that is given by a
  path. It does not accept it for a package that is given by a
  version.
* The tree of a file needs nothing of the system. The template for Hex
  Fiend is in the library in Swift, and the library links no Tcl
  ([10.9](#109-how-tree-works)): the Tcl of the system is deprecated,
  and the App Store refuses a program that names one of its functions.

#### Script Decompiler app

Script Decompiler app is another project. It shows the source, the
listing, the bytes and the tree of a script side by side, and it reads
only what the library makes public. These names are public for it:

| Name                                    | What Script Decompiler app reads of it                                                                                                                                  |
|-----------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `ScriptContainer`                       | the scripts of a file or a folder: `init(examining:)`, `init(at:maximumFiles:)`, `init(at:maximumFiles:sorted:found:isStopped:)`, `scripts`, `defaultScript`, `isCut`   |
| `ContainedScript`                       | one of them: `name`, `file`, `language`, `size`, `isMain`, `bytes()`                                                                                                    |
| `DecompileResult`                       | `codePlaces`, `declarationPlaces`, `scriptRange`, `isRunOnly`                                                                                                           |
| `carriedScripts(of:options:)`           | bytes → `CarriedScript`: the script, with the scripts that it carries as data                                                                                           |
| `CarriedScript`                         | one of them: `size`, `language`, `carried`, `opened`, `isDataAlone`, `isCut`                                                                                            |
| `DecompileOptions.carriedPath`          | the one of them to read, by its place in the tree                                                                                                                       |
| `CodePlace`                             | a part of the source and its code: `kind`, `source`, `function`, `code`, `bytes` ([10.3](#103-how-decompile-works))                                                     |
| `DeclarationPlace`                      | a property, a `use` line or a line of a script object, and where the file stores it: `source`, `slots`, `block` ([10.3](#103-how-decompile-works))                      |
| `DisassemblyFunction`                   | `codeOffset`: where the code of the function is in the file                                                                                                             |
| `Disassembly`                           | `readTokens(_:)`: the parts of the listing, each with its kind; `readParts(_:)`: and what each part is of ([10.2](#102-how-disassemble-works))                          |
| `ListingPart`                           | what a token of the listing is of: `function`, `instruction`, `isHidden`, and `kind` (`offset`, `bytes`, `mnemonic`, `operand`, …)                                      |
| `templateTree(_:)`                      | bytes → `TemplateTree` ([10.9](#109-how-tree-works))                                                                                                                    |
| `TemplateTree`                          | `nodes`, `count`, `error`, `path(to:)`, `preview(of:in:)`                                                                                                               |
| `TemplateNode`                          | one line of the tree: `label`, `value`, `range`, `children`, `isSection`, `isCollapsed`                                                                                 |
| `TemplateSyntax`                        | the kinds of the text of a line: `label(_:)`, `value(_:label:)`, `Piece`                                                                                                |
| `sourceTokens(_:language:terminology:)` | a source text that is no compiled script → `[SourceToken]`                                                                                                              |
| `wrappedText(atPath:)`, `WrappedText`   | the data of a file where a source text can be: its `name`, its `bytes`                                                                                                  |
| `TerminologyDictionary`                 | one dictionary: `name`, `bundleIdentifier`, `sources`, `isLanguage`, `isScriptingAddition`, `entries`, and `builtIn()`, `learned(from:)`, `saved(in:)`, `data(saving:)` |
| `TerminologyDictionary.iconPNG`         | the icon of an old application as a PNG picture, when the dictionary keeps one ([6.4](#64-what-terminology-learn-reads-and-writes))                                     |
| `TerminologyEntry`                      | one word of a dictionary: `kind`, `name`, `code`, `detail`                                                                                                              |
| `ScriptingTerminology.init(_:)`         | the terminology of chosen dictionaries, and of no other one                                                                                                             |

* **The scripts of a file:** `init(examining:)` reads the start of a
  file to tell if it holds a script, so a program can call it for each
  file of a folder. `bytes()` reads the script itself.
* **The scripts of a bundle:** an applet can keep compiled scripts in
  other files than its main script, under any name.
  `init(at:maximumFiles:)` finds every script of a folder, as `list`
  does, so Script Decompiler app shows the same names. It gives a
  bound, and `isCut` tells that the search stopped there.
* **The scripts of a folder, as they are found:** with `found`, the
  same search gives each script as soon as it is known, or in the order
  of the names with `sorted` ([1.8](#18-what-holds-a-script)).
  `isStopped` ends it when the reader closes the folder. `file` tells
  which file of the folder holds a script, so Script Decompiler app can
  show only these files while the search goes on.
* **The scripts that a script carries:** `decompile` opens a loader by
  itself, and one more script with `forceEmbeddedUnwrap`
  ([10.3](#103-how-decompile-works)). A program that shows a file lets
  its reader choose any script of the file, so
  `carriedScripts(of:options:)` gives the tree of all of them
  (`Sources/OSAToolbox/CarriedScripts.swift`): each script with the ones
  that it carries, and `opened`, the one that `decompile` opens in its
  place. `carriedPath` reads one script by its place in the tree:

  ```
  set res to run script «data scpt…»              the input: a loader        []
    set res to do shell script «data scpt…»       the script that it runs    [0]
      use framework "Foundation" …                the script in its data     [0, 0]
  ```

  The script is read itself, and what it carries is not opened.
  `scriptRange` is its place in the input, as for a script that
  `decompile` opens. The tree is 16 scripts deep and has 64 scripts at
  most (`maximumCarriedDepth`, `maximumCarriedScripts`): a script whose
  scripts are not all there has `isCut`. `decompile` opens 8 scripts by
  itself and no more, and a script that is asked for by its place is
  read deeper than that: its reader chose it.
* **A run-only script:** `isRunOnly` is true for a compiled AppleScript
  that was saved without its source text. Script Editor does not open
  such a script, and the tool reads it as any other.
* **A source text:** A file can hold the text of a script and no
  compiled script. The library gives the kind of each word of such a
  text, so that it is drawn in the colours of a decompiled source
  ([10.3](#103-how-decompile-works)).
* **The text that a file wraps:** `wrappedText(atPath:)` finds a source
  text as `ScriptContainer` finds a compiled script
  ([1.8](#18-what-holds-a-script)): in the data fork that a MacBinary,
  an AppleSingle or an AppleDouble file holds, or else in the first
  `TEXT` resource of a resource fork
  (`Sources/OSAToolbox/WrappedText.swift`). The bytes are given as they
  are: the program tells if they are text.
* **The dictionaries:** Script Decompiler app shows the words of each
  dictionary. Its user chooses the dictionaries that a script is read
  with (`Sources/OSAToolbox/TerminologyDictionary.swift`). `builtIn()`
  gives the dictionaries inside the program, `learned(from:)` reads the
  definitions of applications as `osatool terminology learn` does, and
  `data(saving:)` and `saved(in:)` keep what was learned in a file of
  the same format ([10.8](#108-built-in-terminology)).
  `ScriptingTerminology.init(_:)` makes the terminology of a list of
  dictionaries (`Registry.init(dictionaries:)`). A dictionary that is
  left out of the list gives no word, and the next one with its name
  then gives all its own: two applications can have one name.

### 10.2 How `disassemble` works

```
 bytes ──▶ objects ──▶ tables and ──▶ instructions ──▶ checks ──▶ listing
           (1.3)       functions      (3.1)            (4, 5)     text or JSON
                       (2.1, 2.2)
```

1. **Parse:** The tool reads the file into the graph of objects of
   [section 1](#1-file-format), within the limits of [10.5](#105-limits).
   It runs no part of the file.
2. **Find the functions:** The tool takes the functions of the table of
   the script first, then the functions of each script object, in the
   order of the file. After each function, it takes the functions that
   this function holds as literals
   ([2.5](#25-two-kinds-of-script-objects)). A function that two places
   hold is listed once.
3. **Decode:** The tool reads the code of a function from its first
   byte, one instruction after the other
   ([3.1](#31-instruction-format)). When the operand of an
   instruction goes past the end of the code, the listing of the
   function ends there, and the tool reports it.
4. **Check the shape** ([4.1](#41-blocks)).
   * With no finding, the order of the listing is the order in which the
     code runs. The tool then follows the stack in that order
     ([5.2](#52-code-that-does-not-run-with-the-values-that-are-read)).
   * With a finding, the tool follows the code as the runtime does, from
     its first byte to every address that an instruction can lead to
     ([5.1](#51-code-that-does-not-run-in-the-order-it-is-read)). It
     marks each instruction that is never reached. It lists the
     instructions that are reached inside other instructions after the
     function. And it follows the stack on every path.
5. **Annotate:** The tool adds to each instruction what it knows and
   what the bytes do not show: a short description of its literal, the
   name of its variable, the words of its code. A word is a hint, not
   source text. The code alone does not say whether the script means a
   class, a property or a parameter, so the tool gives every word that
   the code has. For a descriptor that names an application, the tool
   gives the application.
6. **Print** the listing, as text or as JSON.

```
function[2] "run" arguments=nil
  ; not the code of a compiler: a run may not follow the order of the listing
  ; 00000: Jump leads to 0x5, inside another instruction
  00000  590004       Jump                    branch-target=0x5
  00003  61000f       PushLiteralExtended     literal-index=15    ; never reached
  ; reached inside the instructions above:
  00005  0f           Return
```

The parts of a line are in columns: the offset, the bytes, the
mnemonic, the operands, then the annotations after `;`. The `;` is 20
characters after the start of the operands. Operands that are too long
for this move it to the next column that 4 divides, so long lines that
follow each other are aligned too:

```
  00000  e0           PushLiteral             literal-index=0     ; "hello"
  00003  2f           MakeObjectAlias                             ; index
  0001a  6200010000   PushParentVariable      parent-depth=1, variable-index=0    ; "current_prefix"
```

The JSON form has the same content. A key whose value is empty is
omitted. So the listing of compiled code has no `findings`, no
`unreachable` and no `hidden_instructions`.

| Key                               | Value                                                                               |
|-----------------------------------|-------------------------------------------------------------------------------------|
| `schema_version`                  | the version of this JSON form: 1                                                    |
| `fas_version`                     | the version of the file: `1.10`                                                     |
| `functions`                       | one object for each function, in the order of the listing                           |
| `functions[].offset`              | the position of the function in its table, or among the literals that hold it       |
| `functions[].name`, `.arguments`  | short descriptions of slots 1 and 3                                                 |
| `functions[].owner`               | the script object of the function                                                   |
| `functions[].path`                | where the function was found: `function[2].literal[2]`                              |
| `functions[].findings`            | `offset`, `kind` (`order` or `values`), `message`                                   |
| `functions[].instructions`        | `offset`, `opcode`, `mnemonic`, `raw_hex`, `operands`, `annotations`, `unreachable` |
| `…operands`                       | `kind` (`literal-index`, `variable-index`, `branch-target`, …) and `value`          |
| `functions[].hidden_instructions` | the same form as `instructions`                                                     |
| `diagnostics`                     | `severity`, `stage`, `offset`, `function`, `opcode`, `message`                      |

With `--all`, the document has `schema_version` and `scripts`. Each
script has its `name`, then the keys above from `fas_version`
([1.8](#18-what-holds-a-script)).

**Colours:** In a terminal, the text listing is in colours. The option
`--color` and its rules are those of `decompile`
([10.3](#103-how-decompile-works)). The code that writes a line knows
what each part of it is, so nothing reads the listing again. Each part
has a kind of a source text, and one table of colours draws the source
and the listing:

```
 part of the listing              kind        colour
 the offset and the bytes         comment     faint
 the mnemonic                     keyword     bold
 the value of an operand          number      cyan
 the name of a function           function    bold blue
 a finding, `never reached`       note        yellow
 a placeholder: «U+001B»          mark        reverse video
 all the rest                     plain       no colour
```

An annotation has the kind of what it is, where the code tells it:

```
 annotation                       kind        colour
 "hello"                          string      green           a text of the script
 "plistContent"                   variable    no colour       a name of the author: a variable, a property
 "logMessage"                     function    bold blue       the name of a handler that is called
 12, 1.5                          number      cyan
 event(…) do shell script         command     blue            the word of the event
 'ask ' ask                       constant    cyan            the word of an enumerator
 'prmp' with prompt               parameter   bright blue     the word of a parameter
 'pnam' name                      property    magenta         a property for the dictionary
 'ctxt' text, 'cobj' item         type        bright magenta  a class for the dictionary
 'bhit' button returned           plain       no colour       a class or a property, not told
 application "Finder"             type        bright magenta  the word; the name is a string, green
```

* **Three things are written in quotes:** a text of the script, which
  the file stores as a text, a name, which it stores as bytes, and the
  name of an application, which the tool reads in a descriptor. A text
  of the script and the name of an application are green, as in the
  source. The instruction tells what a name is: a call has the name of
  a handler, and every other name is a variable.
* **An application** is stored as a descriptor, and the summary of a
  descriptor is its type and its first bytes in hexadecimal. Two
  descriptors name an application: an alias record (`alis`), which is
  the target of `tell application "Finder"`, and an application of
  another machine (`aprl`). For these two, the listing adds the
  application as the source writes it:

  ```
   PushLiteral   literal-index=0   ; descriptor("alis",0000…) application "Finder"
   Tell          signed-word=9
   PushLiteral   literal-index=1   ; descriptor("aprl",6570…) application "My App" of machine "eppc://example.com"
  ```

  The annotation is on the instruction that pushes the descriptor.
  `Tell` has no literal: it takes its target on the stack. The tool
  reads the name in the record, so it needs no dictionary. A record
  that was changed by hand can name several applications, and the
  listing gives each one ([5.5](#55-targets)). A script that names an
  application by its path or by its identifier stores a text, which
  the listing shows as it is:

  ```
   tell application "/System/Applications/Calculator.app"
       PushMe, PushLiteral 'capp', PushLiteral "/System/Applications/Calculator.app",
       MakeObjectAlias index
   tell application id "com.apple.finder"
       PushMe, PushLiteral 'capp', PushLiteral "com.apple.finder",
       PushLiteral 'kfrmID  ', MakeObjectAlias key
  ```
* **The word of a class or of a property** has the kind that it has in
  the source, where the dictionaries declare the code as one of the
  two: a word of the language, or a class of Standard Additions (see
  **Tokens** in [10.3](#103-how-decompile-works)). One table of a
  dictionary has both. So any other word of that table, like
  `button returned`, has a kind only where the instruction that follows
  takes the code and tells what it is: a property in front of
  `MakeObjectAlias ; property`, a class in front of `Coerce`. As the
  label of a record it is pushed far from the instruction that takes
  it, and it has no kind.
* **A name that the author made** is a variable in every place, as in
  the source: also in front of `MakeObjectAlias ; property`, where the
  code reads a property of a script, and as the label of a record or
  of a parameter.
* **A listing that `disassemble` did not make** has annotations that
  are texts alone: they have no kind.
* **A character that draws nothing** is drawn as its placeholder, in
  reverse video, as in the source
  ([5.7](#57-characters-that-hide-text)). An annotation in quotes has
  an escape for each character that is not printable, but such a
  character is printable: without colours, a braille blank (U+2800) is
  written as it is. No note says so: the listing is not text for a
  compiler.
* **The JSON form** never has colours: it is for a program.
* **The parts** are read by the command line and by Script Decompiler
  app (`Disassembly.readTokens`). They are part of what the library
  gives to another program.
* **What a part is of:** a second reader gives the same text, and
  says of each token which function and which instruction it belongs
  to, and what it is on the line (`Disassembly.readParts`,
  `ListingPart`):

  ```
    00000  e0     PushLiteral   literal-index=0   ; "hello"
    │      │      │                           │     └ annotation
    │      │      └ mnemonic                  └ operand 0
    │      └ bytes
    └ offset
  ```

  A line is of one function, or of one instruction, from its first
  character to its line feed. What the tool wrote about a function is
  of no part:

  ```
  FAS 1.10                                       no part
                                                 no part
  function[2] "run" arguments=nil                function 0
    ; not the code of a compiler: …              no part
    ; 00000: Jump leads to 0x5, …                no part
    00000  590004       Jump                 …   function 0, instruction 0
    00003  61000f       PushLiteralExtended  …   function 0, instruction 1
    ; reached inside the instructions above:     no part
    00005  0f           Return                   function 0, hidden instruction 0
  ```

  So a program that shows the listing beside the source and the bytes
  goes from a token to its instruction, and counts no line.

A finding belongs to one function. It says where the code of that
function is not the code of a compiler. Each finding is also a
diagnostic. The diagnostics also hold the problems of the file itself: a
block that is read as empty, or an identifier with two names.

### 10.3 How `decompile` works

The first three steps are the same as for `disassemble`. Then the tool
uses the method that Pepe Berba's decompiler showed: it runs the code of
each function on a stack of **expressions**, not on a stack of values.

* An instruction that pushes a value pushes a node of the syntax tree.
* An instruction that takes two values and pushes one value makes one
  node from two nodes.

```
 instruction          stack of expressions       statements made
 PushVariable a       a
 Push2                a, 2
 Multiply             a * 2
 GetData              a * 2
 PopVariable x        a * 2                      (x waits for its value)
 StoreResult                                     set x to a * 2
```

**State:** While the tool reads the code of one function, it keeps
this state:

```
 stack     the expressions built so far, like the value stack of the runtime
 blocks    the open blocks, the innermost last; the first one is the body of the handler
 pending   the target of an assignment that waits for its value
 pattern   the parts of `set {a, b} to …` found so far
 logic     the open `and` and `or`
```

**Statements:** An instruction that ends a statement
([3.2](#32-stack)) makes a statement from the expressions on the
stack:

* `StoreResult` with a pending target makes `set x to …`, or
  `copy … to x` when the value went through `Clone`;
* `StoreResult` with no pending target makes a statement from the
  expression itself: a command, or a call;
* `Return`, `Error` and `Exit` are each a statement;
* the last statement of a block has no `StoreResult`: the end of the
  block makes this statement.

**Blocks:** Before the tool reads an instruction, it closes the blocks
that end at the address of that instruction. The block instructions of
[3.4](#34-instruction-set) open the blocks:

| Instruction                                  | What the tool does                                                      |
|----------------------------------------------|-------------------------------------------------------------------------|
| `TestIf`                                     | opens an `if` with the expression on top, and notes where `else` starts |
| `Jump` forward, in the first part of an `if` | gives the end of the `if`: an `else` part follows                       |
| the address of `else`, with no such jump     | closes the `if`: it has no `else`                                       |
| `LinkRepeat`                                 | opens a `repeat`, which is a plain `repeat` until a test says more      |
| `RepeatNTimes`, `RepeatWhile`, …             | gives the open `repeat` its kind, its values and its variable           |
| `ErrorHandler`                               | opens a `try`, and notes where `on error` starts                        |
| `EndErrorHandler`, `HandleError`             | ends the first part, then reads the names of `on error`                 |
| `Tell`, `Consider`, `BeginTimeout`, …        | opens the block with the values on top; its end instruction closes it   |
| `And`, `Or`                                  | keeps the left side until the address where the right side ends         |

**Values:** A literal becomes a node: a text, a number, a list, a
record, an application, a date, or raw data. All the conversions of one
run of the tool know what the others converted, and a large value is
written in full once ([10.5](#105-limits)). So a file cannot make the
output grow without end.

**`get`:** `GetData` on an AppleScript reference is the `get` of the
source. The compiler also adds a `GetData` automatically in some places
([4.9](#49-where-the-compiler-reads-a-reference)). In these places, the
tool prints no `get`. A variable that a word names is read in the same
way as a reference ([4.5](#45-a-variable-that-a-word-names)).

**Names:** The tool prints a variable with its name from slot 5. A name
that is stored as a code is printed with its word, or with its raw form
([6.2](#62-a-word-that-names-a-property)). A variable that has no name
is printed as `arg_0` or `var_0`. Two variables with one name are
printed under two names ([5.3](#53-names)). Then the handler gets the
`local` and `global` lines that it needs. The rule comes from
[2.4](#24-names-four-ways-to-reach-a-value): when the code reads a name
with the instruction that is not the usual one for its place, the source
declared that name.

**Script:** The tool reads the entries of the table in order, which
is the order of the source. A value becomes a `use` line or a property.
A script object becomes `script … end script`. A function becomes a
handler. When the run handler is the last entry, the tool prints it as
the statements at the top level
([7.2](#72-what-a-compiled-script-does-not-keep)).

**Checks:** Before the tool reads the code of a function in this
way, it checks the shape of the code ([4.1](#41-blocks)) and it follows
the stack ([3.2](#32-stack)). After each instruction, the tool
compares two numbers: the number of expressions that it holds, and the
number of values that the system has on its stack. A difference means
that the tool does not read the instruction as the system runs it. The
tool reports the difference:
`MessageSend leaves 2 values to read where the system has 1`.

**Comments:** While the tool reads the code of a function, it notes
where each statement is: the instruction that made it, and for a block,
the instruction that opened it and the instructions of its statements.

```
 00000  PushVariable y, Push2, GreaterThan
 00003  TestIf → 0x10                           if y > 2 then          made at 3
 00006  PushVariable y, Push0, MessageSend log
 0000b  StoreResult                                 log y              made at 0xb
 0000c  GetResult                                   (an empty line)    made at 0xc
 0000d  Jump → 0x11                             end if                 its statements: after 3, up to 0x10
```

Then the tool reads the comments of the function from the stored source
([2.6](#26-the-stored-source)), and puts each one where its offsets
say:

```
 on a line of its own          in the innermost block that holds its offset, before
                               the first statement made at that offset or after it
 at the end of a line          after the statement made between its two offsets
 at the end of the first       the first statement of the block that holds its
 line of a block               offset
```

A comment whose statement is not found is put on a line of its own. An
empty line of the source is placed like a comment on a line of its own.

The last statement of a loop has one instruction more than the same
statement in another place. The compiler keeps a copy of its value
with `Dup`, before `StoreResult` ([3.2](#32-stack)), and the record of
that line ends before the `Dup`:

```
 0007  PushVariable x, Push0, MessageSend log    log x -- a comment: 7 to 12
 000c  Dup
 000d  StoreResult
 000e  Jump 0x6                                  end repeat
```

So the tool notes such a statement at its `Dup` (`State.madeOffset`).
Before, it noted the `StoreResult`, which is after the end of the
record: a comment at the end of that line was printed on a line of its
own, and a `get x` there lost its `get`.

A statement that the stored source writes in a form of its own, like
`if x then y`, is found the same way: it is the statement made between
the two offsets of the record. The form is noted on it when it is a
statement of that kind.

The form of an expression, like `first item of x`, `x's name`,
`a is not b` or `the x`, is found by one offset. After each
instruction, the tool notes the expression that the instruction left
on top of the stack, when no instruction before had made it: the
expression, the offset after the instruction, and whether a `GetData`
follows (`State.noteMade`). The `get` that `GetData` puts around an
expression is not noted: it is no expression of the source. A record
of the stored source has the offset where the code of its expression
ends ([2.6](#26-the-stored-source)). So `Decompiler.addForms` gives
the form of each record to the expression that was noted at this
offset. For an expression that `GetData` reads, the forms at the next
offset are taken too, when no expression was noted there: this is the
value of a `return` statement.

An expression takes one form of each kind, and only a form for its
kind of expression: a comparison takes words, a `not` takes the `not`
of `does not contain`, `me` and `it` take `my` and `its`. Two records
of one kind that give two forms at one offset give no form of that
kind: no compiler writes them. Two records that give the same form
there are one: in `the x's the name`, the two words `the` end at one
offset, and the tool prints `the x's name`. The word `the` before a
target that is a variable has no offset: it goes to the target of the
`set` or `copy` statement made between the two offsets of the record
of that statement.

The printer then uses a form only where the compiler was asked that
it changes nothing of the code
([7.2](#72-what-a-compiled-script-does-not-keep)): see
`SourceFormatter.bare`, `comparison`, `negated`, `inContainer`,
`everyClass` and `ordinal`.

A `using terms from` block ends at the offset that the stored source
has for it: the statements that start before that offset are those of
the block, and the words of its application are known up to there.
Without a stored source, that offset is the one of the `StoreResult`
that follows the `GetResult` of its empty last line, when the code has
them ([4.1](#41-blocks)).
A comment among the declarations of a script has no offset: it goes with
the declaration that follows it, which is found by its kind and its
name. A `use` line has no name: the `use` lines are taken in order,
when the source has as many of them as the script. Each declaration
also gets its place in the source. When these places grow from one
declaration to the next, the declarations are printed with the layout
of the source. The lines of the source that end a block take the place
of the empty line that the code has there
([7.3](#73-what-is-known-to-differ-from-apples-tools)).

**Source:** The printer writes the tree part by part: a script and
its members, the header of a handler, the statements and the blocks, the
values and the operators, the calls, the object specifiers, the texts
and the names. It decides three things:

* a code is printed as a word only where the compiler knows that word
  ([6.1](#61-where-a-word-is-known));
* parentheses are printed where the language needs them, and where
  Apple's tools print them;
* no character that hides text is printed unchanged
  ([5.7](#57-characters-that-hide-text)).

**Tokens:** The printer does not write plain text. It writes pieces,
and each piece has a kind. The printer knows the kind when it writes
the piece. So no lexer reads the source of an AppleScript again. The
kinds follow the styles of Apple's formatter, which Script Editor
shows: a word of a dictionary has the kind of what the dictionary
declares for its code.

```
 kind        AppleScript                         JavaScript
 plain       spaces and ends of lines            the same, and what is no token
 keyword     if, tell, contains, of              if, function, return
 operator    & + - = ≠ ( ) { } , :               + - = ( ) { } , ;
 comment     a comment of the file               // text, /* text */
 note        a comment that the tool wrote
 string      "text", and the text of a date      "text", 'text', `text`, /regex/
 number      12, 1.5E+3                          12, 0x1f, 1.5e3
 constant    true, ask, current application      true, null, undefined
 command     display dialog, make
 parameter   with prompt, above, number
 type        window, text, missing value
 property    name, length, pi, tab               a name after a `.`
 function    the name of a handler               a name in front of `(`
 variable    every other name of the author      every other name
 raw         «class furl», «event sysoexec»
 mark        «U+202E», 0x00ce0003
 hidden      a no-break space                    the same, and an escape
```

* **A text literal in the code of the printer** is syntax of the
  language: its words are keywords and its signs are operators. Every
  other text is made with its kind (`SourceText`). A text without a
  kind cannot be added to the source: the code does not compile.
* **`comment` and `note`** are two kinds, because a comment of the file
  is text of its author and a note is text of the tool
  ([5.8](#58-a-stored-source-that-is-not-the-source)).
* **`mark`** is the placeholder that the tool writes in place of a
  character that hides text: the character is not in the source. A code
  with a control byte is a placeholder too, inside its raw form: in
  `«constant pSEL0x00ce0003»`, the code `0x00ce0003` is a `mark` and
  the rest is `raw` ([1.6](#16-identifiers)).
* **`hidden`** is a character that draws nothing, and that is in the
  source ([5.7](#57-characters-that-hide-text)). Such a token is always
  one character.
* **A word of a dictionary** has the kind of what the dictionary
  declares for its code, wherever the word stands. Apple's formatter
  gives a word its style the same way:

  ```
   the dictionary declares     kind        examples
   a class                     type        text, window, missing value, null, January
   a property                  property    name, length, pi, tab, result, AppleScript
   an enumerator               constant    true, ask, current application
   a command                   command     display dialog, count
   a parameter of a command    parameter   with prompt, buttons
  ```

  So `missing value` is a `type`: the compiler stores the class
  `msng`, as it stores `ctxt` for `text`. `pi` and `tab` are properties
  of the language. A code that is a class and a property is a class:
  `version of x`, `month of d`, `class of x`.
* **A class or a property:** One table of a dictionary has both. A
  class of an application is known by its plural name
  ([6.5](#65-plural-names)). For the language, the list
  `languageProperties` has the 64 words that are properties, and every
  other word of the language table is a class.
  `Scripts/property-words.swift` makes the list. For each code it
  compiles `get «class pnam»`, never runs it, and reads the style of
  the word that Apple's formatter writes back. A word of an application
  that is no class of it is not told: it is a `property` where a
  property is named, and a `type` where a class is named. The class
  `prop` has no word in the language, and it is a class: the compiler
  stores `properties of x` as every `prop` of x, so `properties` is a
  `type` there.
* **The same word in another place** keeps its kind. A variable that a
  word names is a `property`: `on join(quote)`
  ([6.2](#62-a-word-that-names-a-property)). So is the label of a
  handler: `given size:x`. A parameter of a command is a `property`
  when the dictionary declares the same code as one, with the same
  word: in Standard Additions, `user name` is a parameter of
  `do shell script` and a property of a URL.
* **A name that the author made** is a `variable`, also where it names
  a property of the script, labels a record or labels a parameter of a
  handler: `property greeting : "Hello"`, `{total:1}`, `given flag:x`.
  The same name is a variable where the script reads it:
  `set x to greeting`, `total of r`. Apple's formatter gives these
  places one style, and the name of a handler has that style too. Here
  the name of a handler has a kind of its own, `function`.
* **The words of a statement** have the kinds that Apple's formatter
  gives them:

  ```
   error "x" number 1 from y to z        parameter   number, from, to, partial result
   on findIt of x above y                parameter   a preposition: above, for, thru
   use AppleScript version "2.4"         property    AppleScript; `version` is a parameter
   use framework "Foundation"            type        framework, scripting additions, application
   with timeout of 5 seconds             type        seconds
   application "X" is running            property    running
   window id 3, folder named "x"         constant    id, named: the form of the key
   me, it                                keyword
  ```

* **What is not as in Script Editor:** Apple's formatter has two styles
  for each of these five: a command, a parameter, a class, a property
  and an enumerator. The second style has `Dynamic` in its name in
  `AppleScript.h`, and most words of scripting additions have it. The
  tool has one kind for the two. Apple writes `'s` in the style of the
  word in front of it, and here it is a `keyword`. The tool also has
  kinds that Apple's formatter does not have: `number` and `operator`,
  and `note`, `raw`, `mark`, `hidden`.
* **The test:** `Tests/OSAToolboxTests/AppleStyleTests.swift` compares
  the two for every probe and for the showcase ([10.6](#106-tests)). It
  compiles each one with OSAKit and never runs it. Then it reads the
  style of each word in the source that Apple's formatter writes, and
  the kind of the same word in the source of the tool. Like the other
  tests that use Apple's tools, it runs only with
  `OSATOOL_APPLE_TOOLS`. Apple's formatter gives a font and a colour,
  not the name of a style, so two styles that look the same in the
  settings of Script Editor are taken as one.

The source of a JXA script is text that the tool did not write. A small
lexer reads it, without the grammar of the language
(`Sources/OSAToolbox/JavaScriptLexer.swift`). It never fails: the text
of a JXA script can be any text.

* A `/` starts a regular expression after an operator or a keyword. It
  is a division after a name, a number or `)`.
* A line ends at a line feed, at a carriage return, at U+2028 and at
  U+2029, as in JavaScript. So a `//` comment ends there, and the code
  that a file hides after such a separator is not shown as a comment.
* Each hidden character is a token of its own, of both lists of
  [5.7](#57-characters-that-hide-text): the tool did not write this
  text, so it has no mark.

**A source text that is no compiled script:** A `.applescript` file
and a `.js` file hold the text that their author wrote. The commands
read compiled scripts only. The library cuts such a text into tokens
for Script Decompiler app, which draws it in the colours of a
decompiled source: `sourceTokens(_:language:terminology:)`, in
`Sources/OSAToolbox/SourceTextTokens.swift`. The tokens come in the
order of the text, each one starts where the one before ends, and
together they are all of the text.

* **JavaScript:** The lexer of a JXA script reads the text. A hidden
  character is not a token of its own here: the program finds the ones
  that the text of a token has (`HiddenCharacter.read`).
* **AppleScript:** No code says what each word is, so another lexer
  reads the words (`Sources/OSAToolbox/AppleScriptLexer.swift`). It does
  not read the grammar, and it never fails: the text can be any text.
  It looks up each word in the dictionaries of the program
  (`SourceWords`, in `Sources/Terminology`). The longest words that a
  dictionary has are one token, like `display dialog`. A word that no
  dictionary has is a variable, and it is the name of a handler after
  `on`, `to` or `end`, or in front of `(`.
* **The words of an application:** The lexer follows `use application`,
  `tell application` and `using terms from application`. It counts the
  blocks of the language to find the `end` of a block. Inside the
  block, a word is read with the dictionary of that application, as
  the compiler does. A line of several `tell` opens a block when its
  last `tell` has no `to`.
* **What is not exact:** A word of a dictionary that the author uses
  as the name of a variable has the kind of the word. A word of an
  application that the program does not know is a variable. The source
  of a compiled script has no such limit: the code says what each word
  is.
* **The time:** The text can be any text, also one that is made to be
  slow. It is read once, in a time that grows as its size. A `«` or a
  `|` that nothing closes on its line is looked for once for the line.
  The words of an application are a table of thousands of words: they
  are made once for its name, for 32 applications at most, and every
  application that no dictionary describes has the same table.

**Colours:** `decompile` prints the source in colours when its output
is a terminal. The option `--color` changes this:

| `--color` | In a terminal  | In a file, or for another program |
|-----------|----------------|-----------------------------------|
| `auto`    | colours        | the text alone                    |
| `always`  | colours        | colours                           |
| `never`   | the text alone | the text alone                    |

`auto` is the default. With `auto`, two variables of the environment
stop the colours in a terminal: `NO_COLOR` with a value that is not
empty, and `TERM` with the value `dumb`. `always` is for a pager:
`osatool decompile --color always a.scpt | less -R`.

Each token is written between two control sequences. The first one
sets a colour or a weight, and the second one sets the terminal back.
The colours are the colours of the terminal itself, so they follow its
theme, light or dark:

```
 keyword     bold                 type        bright magenta
 comment     faint                property    magenta
 note        yellow               function    bold blue
 string      green                raw         red
 number      cyan                 mark        reverse video
 constant    cyan                 hidden      reverse video
 command     blue
 parameter   bright blue          plain, operator, variable: no colour
```

* **A token of several lines** is closed at the end of each line, and
  opened again on the next line. A pager starts each line without a
  colour.
* **A hidden character** is drawn as its placeholder, in reverse video,
  in both languages. So no character of the file is written between two
  control sequences: the only escapes of the output are those of the
  tool.
* **The text in colours:** It is not the source. It has control
  sequences, and a placeholder does not compile to its character. When
  the tool drew a placeholder, a note says so:

```
note: the source text has characters that a terminal does not show as they are (U+00A0): each one is printed as a mark, like «U+00A0» (--color never prints the characters themselves)
```

Without colours, nothing changes: the source of an AppleScript is the
same in a terminal and in a file, and the source of a JXA script
follows the rule of [5.7](#57-characters-that-hide-text).

**Places:** The tool knows which instructions each statement of the
source was read from, and where the code of each function is in the
file. The library keeps this with the result of `decompile`
(`DecompileResult.codePlaces`, in `Sources/OSAToolbox/CodePlace.swift`).
It is part of the public interface: Script Decompiler app reads it.

A place is a part of the source text, with the code of that part:

```
on stackResultProbe()                 handler      source 0 ..< 1432    code 0x000 ..< 0x16f
    log "=== Basic IF ==="            statement    source 26 ..< 48     code 0x000 ..< 0x006
    set x to 10                       statement    source 53 ..< 64     code 0x006 ..< 0x00a
    if x > 5 then                     statement    source 69 ..< 127    code 0x00a ..< 0x019
        log "x is greater than 5"     statement    source 91 ..< 116    code 0x010 ..< 0x018
    end if
```

* **The source:** A range of bytes of the source text, in UTF-8. It
  starts after the margin of the first line, and it ends before the
  line feed of the last line. A comment of the file at the end of a
  line is not in it.
* **The function:** The offset in the file of the first byte of its
  code. The parser notes where each string of bytes is in the file
  (`Vector.bytePlaces`), so each function has this offset
  (`Function.codeOffset`). A function of the listing has the same
  number (`DisassemblyFunction.codeOffset`). The line `#!` in front of
  a script is counted.
* **The code:** Offsets in the code of the function, from the first
  instruction to after the last one. With the offset of the function,
  they are bytes of the file.

The places are in the order of the text. Two places are one inside the
other, or one after the other.

* **A line:** From the first instruction that was read after the
  statement before it was made, to the instruction that made the
  statement. Between two statements, the compiler writes instructions
  that belong to none of them, like `StoreResult`. They are in the
  range of the statement that follows.
  The last statement of a loop is noted one instruction earlier, at
  its `Dup`, for the comments of the file (`State.madeOffset`). Its
  range still ends after the `StoreResult` that made it.
* **A block:** From the first instruction of its first line to the
  last instruction of its last list of statements. The instructions
  that no statement inside it has are its own: the test of an `if`,
  and its jumps.
* **An `else if` part:** It is an `if` statement in the code. Its place
  goes from its line to the line before `end if`.
* **A handler:** All of the code of its function. The statements of a
  script are its run handler.
* **A script object that a handler makes:** It is in the text of one
  statement of that handler. Each of its handlers is another function.
  The system makes the object with one more function, its initializer,
  which answers the event `ascr` `init`: it gives each property its
  value, and it defines each handler. So three more kinds of places
  are told, and a text can have two of them:

  ```
  script counter             handler      the initializer: all of its code
                             statement    the handler around: DefineActor
      property n : start     statement    the initializer: the value, PopVariable
      on bump()              statement    the initializer: DefineProcedure
                             handler      bump
      end bump
  end script
  ```

  Of two places of the same text, the first one of the list is around
  the other. The initializer is around the statement that makes the
  object, and the instruction that defines a handler is around that
  handler: a program that gives each line to the smallest place keeps
  the lines where they were, and goes from an instruction of the
  initializer that is of no property to all of the object. The
  decompiler keeps these instructions with what it makes from them
  (`MemberCode`: `Property.code`, `Handler.definition`,
  `ScriptObject.initializer`, `ScriptObject.definition`).
* **No place:** A comment of the file, an empty line, a `global` line,
  a label and a note of the tool are no code. A property, a `use` line
  and a script object that no handler makes are no code either: see
  the declarations below.
* **A script inside the file**
  ([5.6](#56-a-script-inside-a-script)): The places are counted in the
  script that is printed. `DecompileResult.scriptRange` says where that
  script is in the file.

In the code of a compiler, the statements of one list follow each other
in the code, and they share no instruction. In a file changed by hand,
a block that is not closed ends with the code, and two ranges can share
instructions ([5.1](#51-code-that-does-not-run-in-the-order-it-is-read)).

The decompiler notes the two offsets of each statement when it makes
it (`CodePlaces` in `Sources/Decompilation/State.swift`), and each
handler of the tree keeps them (`HandlerCode`). The printer makes the
text of a statement from the texts of its parts. It notes the place
when the text of the statement is whole, and a place moves with its
text when the text is put in a larger one (`SourceText.places`).

**Declarations:** A property and a `use` line are no code: the file
stores them as data. The library tells where
(`DecompileResult.declarationPlaces`, in the same file), for a program
that shows the source beside the bytes of the file:

```
use framework "Foundation"     source 0 ..< 26     its item of the list of imports
property greeting : "Hello"    source 28 ..< 55    its name, in the names of the table
                                                   its value, in the table
```

A place of this kind has the line, with no margin and no comment of
the file, and slots. A slot is a block of the file and an index in it:
the block names its objects by references, one for each slot.

```
0000061a  pointer block, 9 references     the table: the block at 0x61a
00000625    [3]: #32                      the value of `greeting`: the slot 3
```

* **The block:** The offset in the file of its first byte, the byte of
  its kind. The parser notes it for each block that it reads
  (`Vector.place`), and the line `#!` is counted, as for a function.
* **The object:** It is stored after the references of its block, or in
  another place when a slot that is read before names it too: a script
  that keeps its source text has the text of a property there first.
  The tree of the file has every block with its slots
  ([10.9](#109-how-tree-works)), so the block and the index are enough
  to find the bytes.
* **A property:** The slot of its name, in the names of its table, and
  the slot of its value, in the table: the entry 3 has the name 1. The
  value of `property parent` is in the block of the script, so that
  line has the slot of the parent too.
* **A `use` line:** The slot of its item in the list of imports. `use
  AppleScript` has no item: it has the slots of the list. A library
  with a name is a property too, and it has the slots of both.
* **A script object:** One that the file stores whole is no code. Its
  two lines, `script helper` and `end script`, have a place each, with
  the same block: the offset of the block of the object
  (`DeclarationPlace.block`), which holds all that is inside the
  object. They also have the slot of its name, in the names of the
  table around it, when an entry of that table holds the object alone.
* **A script object that a handler makes:** It is code, and so are its
  properties: they are places of the code, and they have no place of
  this kind.

The decompiler keeps the slots with each line that it reads from a
table (`Property.stored`, `Use.stored`, `ScriptObject.block`), and the
printer notes them with the text of the line, among the places of the
code (`SourcePlace.slots`, `SourcePlace.block`).

**Strict mode:** Without strict mode, the tool continues after a
problem, and reports it. In strict mode, the first problem of a function
is an error.

* When the tool made the whole source, with diagnostics, the library
  throws `StrictDecompilationError`. This error holds the source and the
  diagnostics.
* When the tool stopped before the end, the library throws another
  error.

The command then writes the error on standard error, writes nothing on
standard output, and ends with status 1.

### 10.4 How the `strings` pass works

A pass changes the syntax tree after the tool has read the code, and
before it prints the source. There is one pass today: `--pass strings`.
It joins text that was split into pieces:

```applescript
set a to "cu"
set b to a & "rl " & (ASCII character 45)    -- printed as: set b to "curl -"
do shell script b
```

`&` joins texts, but it also joins lists and records. So the pass joins
a chain of `&` only when every part is proven to be text. It does not
change a chain that has a part of unknown type.

These values are proven to be text:

* a text between quotes;
* a variable that the pass follows, and that holds text;
* a chain of `&` whose parts are all proven to be text;
* `x as text`, `x as string` and `x as Unicode text`;
* the result of `do shell script`, when the command is sent to the
  script itself;
* `quoted form of x` and `POSIX path of x`;
* `ASCII character n`, sent to the script itself, where `n` is a known
  whole number from 0 to 127;
* a call to a handler of the script that only builds text, with the
  conditions below: the pass replaces it by the text;
* a constant of the language, and a text made from code points, with
  the conditions below.

The pass reads `do shell script` and `ASCII character` only when no
handler of the file answers the command: see
[Commands that the script answers](#commands-that-the-script-answers).

The pass follows the value of a variable only where no other code can
change that variable. So it does not follow:

* a property, or a name of an enclosing script;
* a variable that is set by a pattern (`set {a, b} to …`);
* in the run handler of the script, a global that another handler
  declares with `global`, or uses as `my a`;
* a variable whose letters are those of two names of the file: `foo`
  and `|Foo|` are two names for the system ([1.6](#16-identifiers)),
  and the pass does not tell one from the other.

The pass does not follow a variable that the handler declares with
`global`. In a handler that has `a reference to`, or a script object,
the pass follows no variable: such code can change a variable with no
`set` that the reader sees. The pass also follows no variable in a
script object that is defined in a handler: its variables can come from
that handler.

What the pass knows about a variable depends on the blocks:

| After this block                                                      | What the pass still knows            |
|-----------------------------------------------------------------------|--------------------------------------|
| `if` … `else`                                                         | only what the two parts agree on     |
| `repeat`                                                              | nothing: the body can run many times |
| `try`                                                                 | nothing: the body can stop anywhere  |
| `tell`, `considering`, `ignoring`, `with timeout`, `using terms from` | the same as in the enclosing block   |
| `with transaction`                                                    | nothing: the pass does not read it   |

One form of `repeat` keeps what the pass knows: a loop that only
appends the items of a list to a text. See
[A loop that appends to a text](#a-loop-that-appends-to-a-text).

In a handler whose order or values are not those of a compiler
([5.1](#51-code-that-does-not-run-in-the-order-it-is-read),
[5.2](#52-code-that-does-not-run-with-the-values-that-are-read)), the
pass follows no variable at all. It still joins pieces that are written
side by side.

#### Constants of the language

Five words of the language hold text: `space`, `tab`, `linefeed`,
`return` and `quote`. The pass takes such a word for text, so it joins
the pieces around it: `"a" & quote & "b" & "c"` is printed as
`"a" & quote & "bc"`. It does not replace the word by its text.

Such a word is a global
([2.4](#24-names-four-ways-to-reach-a-value)), and any code can give it
another value. Then it can hold a list, and `&` makes a list:

```applescript
set space to {1}
return space & "c" & "d"           -- {1, "c", "d"}
```

So the pass takes a constant for text only when two things are true:

* **The code reads the word as a global** (`PushGlobal`). The same code
  as a value is a class ([6.2](#62-a-word-that-names-a-property)):
  `«class spac» & "c" & "d"` is a list of three items.
* **The file has no form that can change the constant:** The pass looks
  for these forms in the whole file: in every handler, and in every
  script object.

| In the file                                         | The constant after it              |
|-----------------------------------------------------|------------------------------------|
| `set space to {1}`, `copy {1} to space`             | `{1}`                              |
| `set {space, x} to {{1}, 2}`                        | `{1}`                              |
| `set space of AppleScript to {1}`, or `of me`       | `{1}`                              |
| `tell AppleScript to set space to {1}`              | `{1}`                              |
| `property space : {1}` at the top level of a script | `{1}`: the property is that global |
| `property space : {1}` in a script object           | not changed                        |
| `space of x`, which is only read                    | not changed                        |

The pass does not look at what the form does. A reference can be kept
and set later (`a reference to space of AppleScript`). So with each form
of this table, also the last two, the pass leaves every chain that has
this constant. The other constants stay text.

A variable can have the name of a constant: `on f(space)`,
`repeat with space in x`. The code reads it as a variable
([4.4](#44-a-name-that-becomes-a-variable)), and the global keeps its
value. The pass follows such a variable like any other one.

The compiler refuses two other uses of such a word: a handler named
`quote` (error -2741), and a `local tab` line (error -2754). A
`global quote` line changes nothing: the script compiles to the same
file with the line and without it.

One case is not seen: code that is not in the printed source. A handler
of a script that is loaded from another file, or that is made from a
text with `run script`, can change a constant of the script that calls
it.

#### Text made from code points

A piece can be a text that is made from code points. The pass reads
three forms: `character id 65`, `string id {104, 105}` and
`Unicode text id {104, 105}`. Such a form is a request to an object. A
script answers with the text. An application does not:

```applescript
set a to string id {104, 105}          -- "hi": the script is asked
tell current application
    set b to string id {104, 105}      -- error -1728: the application is asked
    set c to character id 65           -- "A": the script is asked
end tell
```

The compiler writes the object in the code. It is `me` for one number
that is written in the source and that is a code point
([4.10](#410-values-that-the-compiler-stores-in-another-form)), and for
`my string id {…}`. It is `it` for every other form: a list, or a
variable. So the pass makes the text only where the script is asked:

* **A form with `me`:** in every block.
* **A form with `it`:** only where no `tell` block is around it, other
  than `tell me` and `tell it`. A script object that is defined in a
  `tell` block is read as a part of that block.
* **A script with the line `use scripting additions`:** The compiler
  adds a `tell current application` block around five commands of
  Standard Additions
  ([4.7](#47-tell-blocks-that-the-compiler-adds)), and the values
  given to such a command are read in that block. So the pass leaves a
  form with `it` in these values:
  `offset of (string id {65}) in "xA"` gives error -1700. The values
  of every other command are read by the script:
  `do shell script (string id {108, 115})` becomes
  `do shell script "ls"`.
* **A handler whose order or values are not those of a compiler:** only
  a form with `me`.
* **Never** in the test of a filter (`whose`), as the object of
  `a reference to`, or as the target of `set` or of `copy`.

Each number must be a whole number that is a Unicode code point. The
pass leaves every other value as it is written:

| Value                         | What AppleScript does                  |
|-------------------------------|----------------------------------------|
| `string id {}`                | `osascript` stops with a crash         |
| `character id 65.5`           | it rounds the number: `"B"`            |
| `string id {104, "105"}`      | it makes a number of each item: `"hi"` |
| `character id 55296`, or `-1` | error -1728                            |
| `text id {104, 105}`          | the compiler refuses this form         |

With a value that the pass does not know, as in `character id n`,
the form gives a text or an error. So the pass joins the pieces around
it: `"a" & character id n & "b" & "c"` is printed as
`"a" & character id n & "bc"`.

The answers of AppleScript in this section do not come from the three
sources of this document. They were checked on macOS 27.2 with
`osascript`, on small scripts that only compute text, numbers and
lists: no shell command, no other application, no file.

#### Commands that the script answers

A command with no target goes to the script first. A handler with the
name of the command answers it, and the system does not:

```applescript
return ASCII character 65    -- "mine", not "A"

on ASCII character n
    return "mine"
end ASCII character
```

The pass reads three commands: `ASCII character`, `ASCII number` and
`do shell script`. With such a handler, the first one does not give the
character, and the last one can give a list:
`(do shell script "x") & "a"` is then a list, not a text.

| Where the handler is | The code for which it answers                                                             |
|----------------------|-------------------------------------------------------------------------------------------|
| in the script        | all the code of the file, also the handlers of a script object                            |
| in a script object   | the handlers of the object, and a handler of the script that is called through the object |

The rule of the pass is simpler: when a handler for a command is in
any place of the file, the pass reads that command in no place of the
file. It prints `ASCII character 65` as it is written, it does not take
the result of `do shell script` for a text, and it reads no handler
that is made of the command.

The pass does not see one case: a script in another file that is the
parent of this one can answer the command.

#### A loop that appends to a text

A script can also build a text with a loop, in the handler that uses
the text:

```applescript
set command to ""
repeat with n in {108, 115}
    set command to command & character id n
end repeat
do shell script command & " -l"    -- printed as: do shell script "ls -l"
```

After a `repeat` block the pass knows nothing, because it does not
count how many times the body runs. This loop is the exception: the
list tells it. The loop stays in the output as it is written. The pass
uses the text only in the lines after the loop.

The pass reads the loop only when all of this is true:

* **One statement:** The body of the loop is one statement, and it
  appends to a variable: `set x to x & …`.
* **The text before the loop:** The pass follows that variable, and
  knows its text.
* **What is appended:** Each item of the list, or `character id` of
  each item. A number can be added to the item, or subtracted from it:
  `character id (n - 3)`. The form `character id` must be text at this
  place: see [Text made from code points](#text-made-from-code-points).
* **The list:** It is written in the line of the loop, or it is in a
  variable that no other name can reach yet (see **A list can change**
  below). Its items are texts between quotes when the loop appends the
  item, and whole numbers that are code points when the loop makes a
  character.

The variable of the loop is a reference to an item of the list. `&`
and `character id` read the item itself, so the loop above gives
`"ls"`. With no item, the loop does not run, and the text stays as it
was.

The pass does not read an item of another type. `&` makes a text of a
number with the settings of the Mac: `"a" & 2.5` is `"a2,5"` on a Mac
that writes numbers with a comma. `character id` rounds a real number
and makes a number of a text
([Text made from code points](#text-made-from-code-points)).

After the loop, its variable is still a reference to the last item. So
the pass does not follow that variable, and it forgets every list:

```applescript
set s to ""
set codes to {104, 105}
repeat with n in codes
    set s to s & character id n
end repeat
set contents of n to 72
return string id codes    -- "hH"
```

#### Calls that build text

A script can keep a text in pieces, and build it in a handler:

```applescript
on joinParts(parts)
    set out to ""
    repeat with part in parts
        set out to out & part
    end repeat
    return out
end joinParts

do shell script joinParts({"cu", "rl"})    -- printed as: do shell script "curl"
```

The pass reads the handlers of the script before it changes any code.
It knows the forms below. It finds a form by what the handler does: the
name of the handler and the names of its variables do not matter. The
handler stays in the output, so the reader can check the text.

| What the handler does                                                                                                          | Where the form comes from                   |
|--------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------|
| It returns `string id` or `character id` of its parameter                                                                      | `Otemachi` in `seccon.scpt`                 |
| It starts with `""` and appends each text of a list                                                                            | `deobfuscateStringList` in `demo.scpt`      |
| It starts with `""` and appends a character for each number of a list                                                          | `Roppongi` in `seccon.scpt`                 |
| The same, with a number added to each number of the list, or subtracted from it                                                | [Red Canary's analysis of Atomic Stealer][] |
| It takes `id of` a text, changes each number of that list in the same way, and returns `string id` of the list                 | [SentinelOne's analysis of XCSSET][]        |
| It takes `ASCII number` of each character of a text, changes that number in steps, and appends `ASCII character` of the result | a script of XCSSET                          |

The number that is added or subtracted is written in the handler, or
it is the second parameter. For this number, for a code point and for
`ASCII character`, the pass follows a variable that holds a whole
number. It also computes the opposite of a number, a sum and a
difference. Each step must fit in a signed integer of 32 bits: beyond
that range AppleScript gives a real number, and `2147483647 + 1` is
`2.147483648E+9`. Each result must be a Unicode code point.

In the form with `id of`, the pass reads the code points of the text
in order, and changes nothing else in them. `id of "A"` is the number
65, not a list, and the loop of the handler then fails. So the text
must have two code points or more.

**The form with ASCII numbers:** The handler reads each character of
the text by its index, and changes its number in steps:

```applescript
on unshift(source)
    set out to ""
    set span to (ASCII number "~") - (ASCII number " ") + 1
    repeat with i from 1 to length of source
        set c to character i of source
        try
            set n to ASCII number c
            set m to n - 8
            if m < (ASCII number " ") then
                set m to m + span
            end if
            set out to out & (ASCII character m)
        on error
            set out to out & c
        end try
    end repeat
    return out
end unshift

return unshift("w{i|wwt( wzs{)")    -- printed as: return "osatool works!"
```

* **The loop:** It goes from 1 to `length of` the parameter, and its
  first statement takes `character i of` the parameter.
* **A step:** It adds a number to the number of the character, or
  subtracts one from it. It can be in an `if` block that compares the
  number with a limit (`<`, `>`, `≤` or `≥`). Such a block has one
  statement and no `else` part. A handler has at most 16 steps.
* **The numbers:** Each one is a constant: a whole number, the second
  parameter of the handler, `ASCII number` of one ASCII character that
  is written in the code, or a sum or a difference of these. It can
  be in a variable that the handler sets before the loop.
* **The `try` block:** It is optional. After `on error`, the handler
  does nothing, or it appends the character as it is.

The two commands work on code points only for ASCII. So the pass
replaces the call only when each character of the text is ASCII, and
each result is a number from 0 to 127. Then no statement of the loop
can fail, and the `try` block catches nothing. For every other text
the call stays as it is written:

| Value                             | What AppleScript gives                          |
|-----------------------------------|-------------------------------------------------|
| `ASCII number "é"`                | 142, the number of the character in MacRoman    |
| a character that MacRoman has not | 63, the number of `?`                           |
| `ASCII character 128`             | `Ä`, the character with that number in MacRoman |
| `ASCII character 256`, or `-1`    | error -1720                                     |
| `ASCII number "AB"`               | 65, the number of the first character           |
| `ASCII number ""`                 | 0                                               |

For the numbers from 0 to 127, `ASCII character` gives the character
with that code point, and `ASCII number` gives the number back: all
128 were compared. A text of ASCII characters has one character for
each code point, also for a carriage return before a line feed.

A handler that counts the characters in another way (`count of`), or
that changes the number with another operation, is not read.

**A list can change:** A second name can reach the same list.

```applescript
set codes to {79, 75}
set other to codes
set item 1 of other to 72
set t to string id codes    -- "HK", not "OK"
```

So the pass keeps a list of numbers or of texts that is set to a plain
variable up to the first read of that name only, and only among
statements that run one time and in order. `result` is a second name
too. An assignment stores its value there, and a handler that is
called can read it, even a handler with no parameter. So the pass
forgets every list at a read of `result`, and at a call that it does
not replace. A list stays a list in the output: only an expression
that makes text becomes a text.

**The handler that a call runs:** The pass replaces a call only when
it is sure that the call runs the handler that it read.

* **The target:** The script is the target of the call: `my f(x)`, or
  `f(x)` where `it` is the script.
* **The place:** The call is not in a script object, where it can reach
  a handler of that object. It is not in a handler whose order or
  values are not those of a compiler.
* **One handler:** One handler of the script has this name, in any
  letter case. No property, no script object and no variable of the
  file has it. A handler is a value, and `set f to g` gives the name
  another handler.
* **No script object:** No script object of the file has a handler or a
  property with this name. A script object inherits the handlers of the
  script, and in such a handler `me` is the script object:

  ```applescript
  on caller()
      return my joinParts({"a", "b"})
  end caller

  script child
      on joinParts(parts)
          return "other"
      end joinParts
  end script

  child's caller()    -- "other": the handler of `child` runs
  ```

* **The same name:** The call and the handler have the same name,
  letter for letter. A call reaches a handler only when the file stores
  the same key for the two ([1.6](#16-identifiers)): `my foo(x)` does
  not reach `on |Foo|(x)`, and `my |Foo|(x)` does not reach
  `on Foo(x)`.
* **No second name:** The file stores no second name with the letters
  of the handler, of its parameters or of its variables, as `foo` and
  `|Foo|`.

The whole body of the handler must be one of the forms: its
parameters, its first assignment, the statements of its loop and the
value that it returns. The variables that it sets must be locals.
With one more statement, or with an argument that is not known, the
call stays as it is written.

**A `local` line:** The handler can start with a `local` line. The tool
prints one where a variable of the handler has the name of a property
or of a global of the script
([2.4](#24-names-four-ways-to-reach-a-value)), and where the source
had one that the table of the variables shows
([7.3](#73-what-is-known-to-differ-from-apples-tools)). The line only
makes its names locals, so the pass does not count it as a statement,
and a name of the line can be a name of the script:

```applescript
property x : "kept"

on shift(t)
    local x
    set x to id of t
    repeat with c in x
        set contents of c to c - 1
    end repeat
    return string id x
end shift

return {shift("jk"), x}    -- {"ij", "kept"}
```

A `local` line that names a parameter changes nothing: the parameter
keeps its value. A handler with a `global` line is not read.

A call also stays after `continue`, as the object of `a reference to`,
and as the target of `set` or of `copy`. `continue f(x)` runs the
handler of the parent. The pass still joins the text in the arguments
of such a call: `continue f("a" & "b")` is printed as
`continue f("ab")`.

When the file reads `result` in any place, the pass replaces no call.
A handler that runs changes `result`, and the code after the call can
read it: `{joinParts({"a", "b"}), result}` gives `{"ab", "ab"}`.

The pass never runs a handler.

The pass does not see one case: a script in another file can have this
script as its parent, and define the handler again.

**The allowance:** A few lines can make a very long text, because each
line can use the text of the line before twice. So the pass copies at
most 16 MiB of known text for one script: the text of a variable that
it puts in a chain of `&`, the text that a loop appends to, and the
text whose characters a handler changes. After that, the variable or
the call stays as it is written.

These facts were checked on macOS 27.3 with `osascript`, on small
scripts that only compute text, numbers and lists.

### 10.5 Limits

The tool reads files that anyone could have made. The time and the
memory that it uses stay in proportion to the size of the file. For
this, the tool has two kinds of limits.

**Limits that stop the reading:** The tool does not read what comes
after such a limit, and it says so.

| What                                            | Limit                 | What happens                                  |
|-------------------------------------------------|-----------------------|-----------------------------------------------|
| the size of the file                            | 64 MiB                | the file is refused                           |
| the objects of the file                         | 1,048,576             | the file is refused                           |
| the references of one block                     | 1,048,576             | the file is refused                           |
| nested objects                                  | 1,024 deep            | the file is refused                           |
| one text or one data block                      | 64 MiB                | the file is refused                           |
| objects without the expected reference          | 6                     | the file is refused, as the system refuses it |
| nested carried scripts                          | 8 deep                | the file is refused                           |
| instructions in one script                      | 1,000,000             | the rest of the code is not read              |
| nested blocks in one handler                    | 1,024 deep            | the deeper blocks are not opened              |
| script objects created in handlers              | 4,096 in all, 16 deep | the other objects are printed empty           |
| nested functions held as literals, in a listing | 64 deep               | the deeper functions are not listed           |
| references of a resource map                    | 65,536                | the other resources are not read              |
| scripts found inside other data                 | 64, in 1,024 readings | the rest of the data is not searched          |
| the bytes of these readings                     | 8 times the data      | the rest of the data is not searched          |
| trailers of the data, and pairs with a magic    | 1,048,576, 4,194,304  | the rest of the data is not searched          |

**Limits that shorten the output:** The tool still reads and prints what
comes after such a limit.

| What                                   | Limit                                     | What is printed                                    |
|----------------------------------------|-------------------------------------------|----------------------------------------------------|
| nested operations                      | 50,000 deep                               | `«expression too deep»`                            |
| one expression that doubles many times | twice the parts of its handler, and 1,024 | `«expression too large»`                           |
| nested values in a literal             | 128 deep                                  | `«nesting too deep»`                               |
| a list or a record used again          | more than 8 values                        | its first values, then `«value too large»`         |
| a text or data used again              | more than 256 bytes of source             | `«long text, 1000000 bytes: "curl -s …"»`          |
| a name of a variable or a handler      | longer than 255 bytes                     | `«long name d712b75b, 4369 bytes: "exercise…"»`    |
| a value that the code made, used again | more than 8 parts, or a call              | `«value printed above»`                            |
| code used again                        | every time after the first                | `-- the code of this handler is printed above`     |
| the spaces in front of a line          | 64 blocks deep                            | a deeper line starts at the same column            |
| findings of one function               | 64                                        | a last finding with the number of omitted findings |
| diagnostics with the same message      | 100                                       | a last line with the number of omitted diagnostics |
| diagnostics in all                     | 10,000                                    | the same last line                                 |

A limit of the second kind never hides what comes after it:

* The tool writes a list, a record, a text and the code of a handler
  in full the first time that it is used, whatever its size.
* The tool writes small things every time: a text as long as a name
  can be, a list of a few items.
* The tool counts nothing from one statement to the next. The rule is
  the same for the first statement of a script and for the last one.
* The script objects in a name like `f of P of O`
  ([2.1](#21-tables)) are written when their names have 256 bytes at
  most, each one counted with its ` of `.
* The tool never omits a statement. A part of a statement that was
  printed before becomes `«value printed above»`, and the tool writes
  the rest of the statement. A part that the statement is the first to
  print, and that it uses many times, is written the first time.

So a file cannot put a large value at its start to hide the command that
follows it.

`disassemble` has no limit on the size of its listing. The listing is
about 64 times as large as the code.

`tree` does not use the parser of the tool, so it has limits of its
own: see [10.9](#109-how-tree-works).

#### A long name

A long name is the one thing that the tool never writes in full. The
name of a variable, of a handler or of a label has 255 bytes at most
([1.6](#16-identifiers)). But a file changed by hand can have a text
where a name is expected, and a text can be long. The system does not
check it: it defines a handler under what the name slot of the handler
holds (`BCDefineProcedure`). The tool printed all of such a name at
each use: a name of 4 KB in a file of 14 KB gave 124 MB of source. So
it now reads a longer name as a short one, which says the size and
shows the first 64 characters:

```
 «long name d712b75b, 4369 bytes: "exercisecontrols…"»
```

The number is a sum of all the bytes of the name, so two long names
with the same start stay two names. `disassemble` still shows all the
bytes of the name.

The name of a file is a text, and this limit is not for it. An alias
record stores the name in UTF-16
([An alias with two names](#an-alias-with-two-names)), and a name of
255 characters there can be more than 255 bytes of UTF-8. The tool
prints it whole.

The name of a call is not a stored name. It is a value of the code,
and damaged code can give any text there: the tool prints a longer one
short in the same way.

No part of the tool can print a longer name. The tree of the source
holds each name in one type (`Name`), which makes the short form, and
the printer writes a name from this type only
(`SourceFormatter.name`). The short form is a name too: it has 255
bytes at most, and it shows fewer characters when 64 do not fit. A
byte that is not UTF-8 is shown as the replacement character, and it
counts as the one byte that the file has.

#### Each thing once

A compiler stores a value once for each place of the source that has
it, and the code of a handler once. So a source that has each thing of
the file once is about as large as the file. A file changed by hand
can use one thing in a thousand places: it can push one text in each
statement, or make the same script object with each instruction. The
tool then printed the same thing each time:

| What the code does                               | Its size  | Source before | Source now |
|--------------------------------------------------|-----------|---------------|------------|
| pushes a text of 4 KB 276 times                  | 11 KB     | 11.4 MB       | 117 KB     |
| uses a small script object 9,985 times           | 606 bytes | 3 MB          | 10 KB      |
| makes a small script object 7,481 times          | 1.2 KB    | 2.4 MB        | 36 KB      |
| copies a call with a name of 4 KB 277 times      | 138 bytes | 1.2 MB        | 3 KB       |
| uses a script object 621 times in one expression | 3.7 KB    | 3.3 MB        | 188 KB     |

So the source has each thing in full once, and each other use is
short:

| What is used again             | What is printed after the first time                                |
|--------------------------------|---------------------------------------------------------------------|
| a text or data of the file     | `«long text, 4369 bytes: "curl -s …"»`                              |
| a list or a record of the file | its first values, then `«value too large»`                          |
| the code of a handler          | its first line, then `-- the code of this handler is printed above` |
| the code of a script object    | `-- the code of this script object is printed above`                |
| a value that the code made     | `«value printed above»`                                             |

The tool keeps no count of what it wrote before, and it has no
budget: a budget leaves room, and each file above used the room that
one budget left. Only what is small is written again:

* **Text and data:** What prints 256 bytes of source at most. The
  longest name has 255 bytes ([1.6](#16-identifiers)), and a name is
  written at each use. The size is what is printed: a control
  character is one byte of the file and 20 bytes of source,
  `(character id 17) & `, so the text above printed 41 KB each time.
* **Lists and records:** Up to 8 values, the list itself and the
  values of the lists inside it counted too, when their texts print
  256 bytes together. Of a larger one, the tool writes the first
  values, and one mark stands for the rest. A part of a value can be
  in two values: two lists can have the same items, and a cell in the
  middle of a linked list can start another list. Such a part is used
  again too.
* **Code:** Never. A table can have one handler under many names, and
  `DefineActor` ([2.5](#25-two-kinds-of-script-objects)) makes a
  script object from the same code each time.

**A value that the code made:** The code computes a value once, and it
can use the result in many places: `Dup` copies the value on top of
the stack ([4.8](#48-forms-that-use-dup-gcswap-and-pop)). The tool
has one node for such a value, and each use printed all of it. For a
call that was also wrong: the source said that a command runs twice,
and the code runs it once.

```
 PushVariable x, Dup, Add         x + x
 (a command), Dup, Concatenate    (do shell script "date")
                                      & «value printed above»
```

So the tool writes such a value again only when it is plain: a name,
a text, a number, and what only puts plain values together, like an
operator, a list or a specifier. It has 8 parts and 256 bytes of text
at most. A call of a handler, a command, `get`, `copy` and a script
object are never plain. The first use is always written, and one
diagnostic for each handler says what the mark stands for:

```
 the handler uses the result of one expression in more than one place:
 it is printed the first time, then as «value printed above»
```

Damaged code can read a text and never print it: the value stays on
the stack. The source would then have the text as marks only. So the
tool writes such a text in a line of its own, before the first
statement that holds its mark:

```
 -- in full, what is printed as «long text, 4369 bytes: "curl -s …"»:
 "curl -s https://…"
 set x to «long text, 4369 bytes: "curl -s …"» & y
```

Real scripts stay far below these sizes. In 562 scripts of the
applications of one Mac, of classic Mac OS and of the test files, the
largest text that is used again is a name of 27 bytes, and the
largest list has 3 values. The largest part that a statement prints
again is a specifier of 3 parts, and no script reads code twice. So
the rule changes nothing in their source.

#### Deep blocks

A line inside a block starts with four spaces for each block around
it, and Apple's compiler accepts many blocks, one inside the other:
1,018 `if` blocks, 1,164 `try` blocks, 1,358 `repeat` or
`with timeout` blocks. With one block more, it stops with
`Stack overflow. (-2706)`. The tool opens 1,024 blocks, so a line
inside them had 4,096 spaces. Code of 61 KB with 1,024 blocks, and
60,000 statements inside them, gave 252 MB of source. The printer now
adds no space past 64 blocks: a deeper line starts at the column of
the block around it, and that code gives 17 MB. In the scripts of
macOS, of the applications of one Mac and of the test files, the
deepest line is 11 blocks deep.

#### The memory of a file, after the work on it

The graph of objects can have loops ([1.4](#14-references)): a script
object points back to its enclosing script. Swift frees an object when
nothing refers to it any more, and the objects of a loop refer to each
other. So Swift never frees them.

When the work on a file is done, the tool empties each container of
the graph that the file stores under a reference
(`Document.takeApart`). A loop is closed by a reference to an object
that was loaded before, so every loop goes through such a container.
After this step no loop is left, and Swift frees the whole graph. The
parser does the same with what it has read of a file that it refuses.

The step is a call in the code that parsed the file. It does not
happen by itself when the document is freed: Swift can free a document
while a value that was taken from it is still in use.

Without this step, a program that reads many files keeps the graph of
each script that has a script object: about 0.5 MB for a script of
80 KB. `osatool decompile --all` on a folder with 400 copies of
`Tests/testdata/showcase.scpt` used 236 MB, and 22 MB on a folder with
one copy. It now uses 2 MB more for the 400 copies than for one copy.

### 10.6 Tests

```sh
swift test

OSATOOL_APPLE_TOOLS=1 swift test
```

* **Unit tests:** Every target has unit tests.
* **Fixtures:** The 86 compiled scripts in `Tests/testdata/compiled`
  must decompile to their `.expected.applescript` file. The six that
  `strings-pass.txt` names are decompiled with `--pass strings`.
  `Scripts/update-expected.sh` writes these files again when a change is
  wanted.
* **Snapshots:** `Tests/testdata/snapshots` holds the expected listing
  of every sample. The tool must print the same bytes.
  `Scripts/update-snapshots.sh` writes the snapshots again when a change
  is wanted.
* **Probes:** `Tests/testdata/probes` holds more than 400 small scripts,
  one for each form of the language: every operator, block, kind of
  handler, object specifier and common command. Each probe is kept
  compiled, with the source that the tool must print for it.
  `OSATOOL_APPLE_TOOLS=1 Scripts/update-probes.sh` compiles the probes
  again and writes that source again. Two compiled forms of one source
  can differ in the content of an alias, which has dates and numbers of
  the file system. So a probe keeps the compiled form of the file when
  the new one holds the same data, and a run changes only the probes
  that changed.
* **Comments:** `Tests/testdata/comments` holds scripts with comments in
  every place where the compiler allows one, and with empty lines. Each
  script is kept with its source, compiled as an editable script, and
  with the source that the tool must print for it. One has every
  statement that can be written in two forms, two have the words of an
  expression that are the same code as other words, and one has its
  own spacing between its declarations. The sources are
  written as the tool prints, so the tool must give each one back line
  for line. Two scripts are compiled run-only. One has the comments that
  such a script keeps. The other has `using terms from` blocks that end
  with an empty line: the tool gives back its source from the code
  alone. Other tests change the text of a comment in these files, as a
  file made by hand could.
  `OSATOOL_APPLE_TOOLS=1 Scripts/update-comments.sh` compiles these
  scripts again. None of them has a `tell` block for an application.
* **Forms:** The stored source of an editable script says how an
  expression was written, and the tool prints these words
  ([7.2](#72-what-a-compiled-script-does-not-keep)). The stored source
  is data of the file, so a file made by hand can give any form to any
  expression. With `OSATOOL_APPLE_TOOLS`,
  `Tests/OSAToolboxTests/ForcedFormTests.swift` does what such a file
  could do: for each probe and each fixture, the tool prints the source
  19 times, each time with one form, or one group of forms, given to
  every expression of the code. Apple's compiler must read each text
  as the same script as the text without the forms. And each probe is
  compiled as an editable script too: the text that the tool prints
  with the forms of that source must compile to the same script.
* **Showcase:** `Tests/testdata/showcase.scpt` is one script that has
  most forms of the language, with a comment on each form that needs
  care. It is made to try the tool, and to show what the tool prints.
  * It is kept with its source, `showcase.applescript`, and it is
    compiled as an editable script. The source is written as the tool
    prints, so the tool must give it back line for line.
  * The snapshots hold its listing, its source with `--pass strings`,
    and its source with `--code-only`.
  * It has a word of every kind that a token can have, except `note`
    and `mark`: only a file that was changed by hand has these two.
  * With `OSATOOL_APPLE_TOOLS`, three more tests use it. Apple's
    compiler must make the same script again from the source. Apple's
    formatter must give each word the style of its kind. And
    `osadecompile` must print the same text, except thirteen lines.
    These lines are cases of
    [7.3](#73-what-is-known-to-differ-from-apples-tools): two real
    numbers, a tab and a line end in a text, the order of the labels
    of a call, three names that need bars, and six words that do not
    compile back to their code.
  * It has `tell` blocks for the Finder, System Events and TextEdit. It
    has no date: the compiler reads the text of a date with the
    settings of the Mac, and this source must compile on every Mac.
  * When it runs, it only returns a text.
  * `OSATOOL_APPLE_TOOLS=1 Scripts/update-showcase.sh` compiles it
    again.
* **Old dictionaries:** `Tests/testdata/aete/Thing.rsrc` is a resource
  file with three `aete` resources of an application that does not
  exist. `Rez` made it from `Thing.r`, with the template of Apple, and
  `Scripts/update-aete.sh` writes it again. The resource 0 has one case
  for each rule of the reader, and the words that the tests expect are
  the words that the compiler of Apple printed for it
  ([6.4](#64-what-terminology-learn-reads-and-writes)). The two other
  resources are for the choice between resources. The file also has
  two icons, drawn for the tests: one for the application and one for
  its documents. The other files of these tests are made in the test,
  byte by byte: a MacBinary file, an AppleDouble file, a compressed
  resource.
* **Forks:** `Tests/testdata/forks` holds a resource fork that
  `osacompile -r scpt:128` wrote, kept as a file, for AppleScript and
  for JavaScript, and the AppleDouble file that `ditto` made for it in
  an archive. A file of the repository cannot have a resource fork: git
  keeps the data of a file only. `hello.scpt.bin` is a run-only script
  that AppleScript 1.0 compiled on System 7.1, as a MacBinary file, and
  `hello-1.0.scpt` is the script that it holds, alone. No tool of today
  makes these two again. `Tests/ForksTests` reads these files,
  and it reads them again with each byte of the header and of the map
  changed. `Tests/OSAToolboxTests/ContainerFuzzTests.swift` gives 3,720
  damaged copies of these files to every reader, the same copies on
  every run, and it checks the promises of the readers
  ([10.7](#107-fuzzing)). The tests of the commands write a real fork
  in a temporary folder. With `OSATOOL_APPLE_TOOLS`, one test asks
  `osacompile` for the fork, and `osadecompile` for its answer.
  `OSATOOL_APPLE_TOOLS=1 Scripts/update-forks.sh` writes the files
  again.
* **Severed scripts:** `Tests/testdata/severed` holds files that hold
  more than one script, to try a reader of scripts on them. Two hold
  scripts side by side: `two-forks.scpt.bin` is a MacBinary file with
  `demo.scpt` as its data fork and `forks/hello.rsrc` as its resource
  fork, and `two-resources.rsrc` is a resource file with the script of
  `forks/hello.rsrc` and the one of `forks/hello-javascript.rsrc`. Four
  hold scripts one inside the other, all made from `seccon.scpt`:
  `does-more.scpt` does more than run the script that it carries,
  `loader-of-does-more.scpt` is the loader with that script as its
  data, `does-more-twice.scpt` is that script with itself as its data,
  and `too-deep.scpt` is ten loaders, more than the tool opens.
  `Tests/OSAToolboxTests/SeveredScriptsTests.swift` makes the four again
  and compares the bytes.
* **Fuzz inputs:** `Tests/testdata/fuzz` holds inputs that once made the
  tool crash, or print without end.
* **Forged scripts:** A file made by hand can have any value in any
  place: a text where a name is expected, a list that holds itself.
  `Tests/OSAToolboxTests/ForgeryTableTests.swift` makes such scripts
  on purpose. It takes the graph of objects of a fixture, puts one
  value of a small catalogue in one place of the graph, and decompiles
  the result. It does so for each place and each value:

  ```
  places    the root, each slot of a block or of a record,
            the two parts of a pair, the four parts of a binding
  values    nothing, a number, a text of 4 KB, a list of 2,000 numbers,
            300 lists one inside the other, the container of the place,
            the root of the script
  ```

  The tool can refuse such a script. It must not crash, it must end,
  and its source must not be larger than 512 times the script, and
  1 MiB more ([10.7](#107-fuzzing)). The table starts after the
  parser, so it writes no file, and the fuzzers check the parser. A
  normal run takes the twelve smallest fixtures: about 2,000 cases, in
  one second. `make forgery` takes the 86 fixtures: about 36,000
  cases, in one minute.
* **Proofs of concept:** `Tests/testdata/poc/string-helpers.applescript`
  builds `"osatool works!"` with three handlers and a character ID.
  Its run-only copy was made with `osacompile -x`. The test reads the
  code with and without the pass. `string-loops.applescript` builds the
  same text with two loops and a handler that changes ASCII numbers.
  That handler has a `local` line, for a variable with the name of a
  property. The same folder holds a script whose code was changed by
  hand, so that it does not run what its source says.
  `guard-skipped.applescript` asks a question in a dialog, then shows a
  second dialog. `guard-skipped.original.scpt` is that source as the
  compiler wrote it. `guard-skipped.scpt` is the same file with three
  bytes changed: the code starts with a jump to the second dialog
  (`59 00 12` in place of `6b 6b 1e`), so the question is never asked.
  The tool tells that jump in a diagnostic, at the offset 0 of the
  code.
* **Styled text:** `Tests/testdata/styled-text.scpt` holds a text in the
  form that old versions of Script Editor stored: MacRoman bytes with a
  style table. No current tool writes a text in this form, so the file
  was made by hand from a compiled script. `osadecompile` reads it in the
  same way.
* **Back references:** `Tests/testdata/backrefs` holds scripts with
  script objects. A script object points back to its enclosing script.
  The parser once could not follow such a reference.
* **JXA:** `Tests/testdata/jxa` holds JavaScript for Automation scripts,
  each one with its source. They were made with
  `osacompile -l JavaScript`. `hello-run-only.scpt` was made with `-x`
  too, and it is the same file as `hello.scpt`.
* **Hex Fiend template:** `Templates/AppleScript Compiled.tcl` is a Tcl
  script, and Hex Fiend cannot run in a test. So `tclsh` runs the
  template, with `Tests/testdata/hexfiend/commands.tcl` in place of the
  commands of Hex Fiend. The template must show every byte of every
  compiled script of `Tests/testdata`, each byte in one entry. On a file
  that it cannot read, it must end with an `Error` entry. These tests
  say that the template agrees with the stand-in commands, not with
  Hex Fiend itself. They run when the system has `/usr/bin/tclsh`.
* **The tree:** The library has the same template in Swift, on commands
  of its own ([10.9](#109-how-tree-works)). The tests keep the two
  texts of the template together. For every compiled script of
  `Tests/testdata`, for the files made by hand and for 120 files made
  at random, the tree of the library must have the lines that the
  stand-in prints. The files made at random have what a compiler does
  not write: a text that is not UTF-8, a number of 40 bytes, a real
  number that two texts give back, a name whose key is in the small
  letters of another table. The commands read numbers of every size:
  the library and the stand-in must show the same text, and give the
  same value to the template. Other tests are of the commands alone:
  each command, a command that fails, the two limits, a tree of
  200,000 nested sections. The text form and the JSON form of a small
  file are compared byte by byte.
* **What Tcl does with a value:** A few texts of the tree are made by
  Tcl itself, not by the template: a real number, a whole number of
  any size, a text in small letters. The library writes them as Tcl
  8.5 does (`Sources/OSAToolbox/TemplateTcl.swift`). The tests have
  values with the text of Tcl, and they give many more to
  `/usr/bin/tclsh`: 14,000 real numbers with every power of two, 600
  whole numbers, every character of two and three bytes of UTF-8.
* **Kaitai description:** `Templates/applescript_compiled.ksy` is a
  description, not a program. So the compiler of Kaitai Struct makes a
  parser from it, in Python, and `uv` runs that parser with
  `Tests/testdata/kaitai/show.py`, which prints what the parser read.
  * The compiler must accept the description with no warning.
  * The parser must read every byte of every compiled script of
    `Tests/testdata`, each byte in one field. For a script that a
    compiler wrote, the list of objects must also end at the trailer,
    after one byte of padding at most.
  * The parser and the template for Hex Fiend must find the same
    objects in each script: the same kinds, references and sizes, in
    the same order. The two files were written apart, and they read a
    script in two ways ([1.9](#19-the-format-for-other-tools)). A
    script with a reference that does not match is not compared.
  * Files made by hand say what the description gives for each kind of
    object, and what it refuses.
  * These tests run when the system has `kaitai-struct-compiler` and
    `uv`, and when `uv` has the module `kaitaistruct`. `make brew`
    installs the compiler and `uv`. `show.py` names the module that it
    needs, and `uv run --script Tests/testdata/kaitai/show.py --check`
    gets it once. In the tests, `uv` runs offline: a test gets nothing
    from the network.
* **Samples:** Real-world samples can be malware, so they stay outside
  the repository. `OSATOOL_SAMPLES=/path/to/samples swift test` also
  disassembles each compiled script under that folder and decompiles
  it in strict mode with and without the `strings` pass.
* **Apple's tools:** `OSATOOL_APPLE_TOOLS=1 swift test` also uses
  Apple's tools to check the source of every fixture, of every probe
  and of the showcase (see [7.1](#71-two-checks)). These tests do not
  run by default, because `osacompile` can start an application to read
  its dictionary. The probes have `tell` blocks for the Finder, System
  Events, Mail, Safari, Terminal, TextEdit, Automator and Script
  Editor. Without this variable, nothing calls `osacompile`. No script
  is ever run. For these tests, Apple's tools get the locale
  `en_US_POSIX`, so the text of a date does not depend on the settings
  of the Mac. One of these tests compiles the probes and the showcase
  inside the test, with OSAKit, and compares the styles of Apple's
  formatter with the kinds of the tokens
  ([10.3](#103-how-decompile-works)).
* **GitHub:** [`.github/workflows/test.yml`][GitHub test] builds the
  package and runs `swift test` on GitHub, with neither variable set. It
  runs on macOS 26, and on macOS 27 with Xcode 27. Xcode 27 is a
  preview, so a failure there does not fail the run. Xcode 26 has an
  older Swift than the package needs. So on macOS 26, the workflow
  installs the Swift of `.swift-version` with swiftly. For the tests of
  the Kaitai description, the workflow installs `kaitai-struct-compiler`
  and `uv` with Homebrew, and gets the module `kaitaistruct` before the
  tests.

### 10.7 Fuzzing

`Scripts/fuzz.sh` builds five [libFuzzer][] targets and runs them on
inputs that libFuzzer makes from seed files. The script needs a
swift.org toolchain, for example one that swiftly installed, because
the Swift of Xcode has no libFuzzer.

| Target        | Its input                              | What runs                                                                                               |
|---------------|----------------------------------------|---------------------------------------------------------------------------------------------------------|
| `scripts`     | a compiled script                      | the whole library, then what a program shows of the result                                              |
| `bytecode`    | the code of one function               | the checks of the jumps and of the stack, the rebuilding of the statements                              |
| `terminology` | a file for `osatool terminology learn` | the readers of a saved file, of a `.sdef` file, of a script suite, of an `aete` resource and of an icon |
| `containers`  | a file that holds a script             | the readers of a fork, and the search for a script inside other data                                    |
| `sources`     | a text                                 | the two lexers, the search for hidden characters, the reader of a tree line                             |

`scripts` runs the most code. After `disassemble` and `decompile`, it
reads what a program shows of the result: the tokens of the source,
the places of its code, the scripts that the script carries, and the
tree of the template, which reads the same bytes with code of its own.
`bytecode` has no file around its input, so every run reaches the
checks and the code that rebuilds the statements. `containers` reads
what holds a script ([1.8](#18-what-holds-a-script)): a resource file,
an AppleDouble file, a MacBinary file.

The seeds are files of the tests: the sample scripts, the compiled
probes, the code of each of their functions, the forks, the source
texts, and some files that the script makes from them. The script
copies them into the corpora at every start, so a new test file is
fuzzed too.

```sh
make fuzz                       # the five targets together, for 15 minutes
make fuzz FUZZ_SECONDS=28800    # the same, for eight hours
make fuzz-containers            # one target
make fuzz-merge                 # make the corpora small again
make fuzz-coverage              # report the code that no input reaches
Scripts/fuzz.sh .build/fuzz/artifacts/containers/crash-…   # run one saved input again
```

The header of `Scripts/fuzz.sh` describes every option. This section
says what a target checks, what the runs found, and why the script is
written as it is.

#### What a target checks

A fuzzer stops on a crash, on an input that takes too long, and on an
input that needs too much memory. A tool that reads files of unknown
origin can also give a wrong answer with no crash. So each target
checks promises of the code on every input, and a broken promise is a
finding:

* **`scripts`:** The tokens of the source are all of the source, one
  after the other. Two places of the code do not overlap. A line of
  the tree shows no byte after the end of the file, and its pieces are
  its text. The source, the listing and the tree are not larger than
  512 times the input, and 1 MiB more.
* **`bytecode`:** Code that has the shape of compiled code reaches no
  instruction inside another instruction. No label is at a place that
  the code never reaches. The two ways to follow the stack agree on
  such code. The source has the same limit of size as for `scripts`.
* **`terminology`:** A saved terminology file is read the same in its
  three forms: JSON, compact JSON, and a zlib stream.
* **`containers`:** A resource, a part or a script is inside the
  input. A reader gives the same answer when the input is a part of a
  larger array. A file that a reader accepts passes the test of its
  first bytes: the walk of a folder reads a file in full only after
  this test. A script that the search found is read again as a script.
  Two scripts of one container have different names, and each one
  gives its bytes.
* **`sources`:** The parts that a reader gives are all of the text,
  one after the other.

The walk of a folder is not fuzzed: it reads no format, and these
functions decide what it does with a file.

With `OSATOOL_FUZZ_VALUES=1`, the `bytecode` target also stops on code
that passes the checks, when the tool does not read this code as the
system runs it. This option is a way to look for such instructions. It
is not a promise.

#### What the runs found

**A slow loss of memory:** After seven hours in one process, the
`containers` target stopped with
`libFuzzer: out-of-memory (used: 2049Mb; limit: 2048Mb)`. The message
named the last input, which was not the cause: the tool lost a little
memory at each input, in the loops of the graph
([10.5](#105-limits)). The tool `leaks` of macOS lists the blocks of
memory that nothing refers to when a process ends, each one with the
calls that made it:

```sh
MallocStackLogging=1 leaks --atExit -- .build/fuzz/swiftpm/release/osatool-fuzz-containers -rss_limit_mb=8192 -runs=0 .build/fuzz/corpus/containers
```

It listed 14,789 lost blocks for one pass over a corpus of 6,203
files. It lists none since the tool takes the graph apart. A normal
run does not find such a loss: with `-fork`, a process fuzzes for five
minutes at most, and another process then replaces it. A run of
several hours with `JOBS=1` finds it.

**A slow printer:** The `bytecode` target found 4 KB of code that the
tool printed in 24 seconds: 512 `try` blocks, one inside the other.
The printer read a line once for each block around it
([6.2](#62-a-word-that-names-a-property)). It now reads each line
once, and it prints that code in 0.36 seconds.

**A source too large for its file:** `scripts` stopped on an input of
14 KB that took more than 10 seconds: it printed 124 MB of source,
with a long text where a name is expected ([10.5](#105-limits)). The
corpus already had smaller inputs of that kind. The largest printed
5.5 MB for 10 KB, and nothing told that it was a problem: the only
sign of a fuzzer for a large source was the limit of 10 seconds.

So `scripts` now checks the size itself, and an input of 14 KB is a
finding when its source is over 8 MB. The limit is above what the
tool printed for the 9,794 inputs of the corpus on that day:

```
source             556 times the input at most
listing             72 times
listing as JSON    202 times
tree as JSON       124 times
```

The table of forged scripts ([10.6](#106-tests)) checks the same
limit. Its first run found the lines with 4,096 spaces
([10.5](#105-limits)): a text of 4 KB in the place of the code of a
handler is 4,096 instructions, and the byte `n` opens a `with timeout`
block.

`bytecode` has the check too. Its input is 4 KB at most, so a limit
of the tool that is a fixed number is soon above the limit of the
check, and the target found several of them. Each finding was one
thing of the file that the source had many times, in the room that a
budget left. So the tool has no budget for it now: the source has
each thing in full once ([10.5](#105-limits)). The code of this
target has four large values among its literals, so that a fuzzer
does not have to make them: a long text, a text of control
characters, a long list, and a handler with a long name.

**Code that no input reached:** A fuzzer prints a number of branches
(`cov`), not the code that it never ran. `make fuzz-coverage` builds
the fuzzers a second time, with the counters of llvm-cov, and it runs
each file of each corpus once. Its first report had `OSAToolbox` at
27%: no target called its lexers and its template, which only a program
that shows a script uses. The target `sources` and the new calls of
`scripts` came from that report:

```
Sources             Lines      Run            Functions      Run
AST                  3909     3793    97.0%         748      701
Bytecode              281      278    98.9%          30       29
ControlFlow          1940     1903    98.1%         237      228
Decompilation        6498     6141    94.5%        1002      918
Extensions            687      627    91.3%         100       81
FAS                  1454     1335    91.8%         192      174
Forks                 211      211   100.0%          34       34
Model                 362      351    97.0%          43       39
OSAToolbox           4362     3813    87.4%         628      529
Passes               1394     1072    76.9%         177      152
Terminology          2352     1937    82.4%         402      338
All                 23450    21461    91.5%        3593     3223
```

The report is in the folder `coverage/report` of the tree. `files.txt`
has these numbers for each source file. `unrun.txt` lists each group
of ten lines or more that was never run, the longest first. The folder
`sources` has each source file, with the count of each line.

Code that is never run is not always a gap of the corpora. Some code
reads a path of the disk, so no input reaches it. The command-line
tool is not in the report, because no fuzzer holds its code.

**A finding becomes a test:** A fuzzer saves the input of a finding in
the folder `artifacts` of its target, and it continues. At the end of
a run, the script lists the files that the run wrote there. After the
problem is fixed, copy the file to `Tests/testdata/fuzz`, so that
`swift test` keeps checking it.

#### Why the script is written as it is

A run uses every CPU of the machine: each target fuzzes in several
processes, with the `-fork` mode of libFuzzer, and the targets share
the CPUs. With 24 CPUs, each of the five targets has 4 processes.
`JOBS=…` sets that number. What this mode does on macOS explains much
of the script:

* **A crash with the status 0:** A fuzzer that stops on a crash prints
  `INFO: exiting: 19712`, and its exit status is 0. So the script does
  not use the status of a fuzzer. It looks at the files that the run
  wrote to `artifacts`, and its own status is 1 when there is one.
* **A fuzzer that ignores Ctrl-C:** The main process of a fuzzer
  ignores the signal while one of its processes runs (`ExecuteCommand`
  in `FuzzerUtilDarwin.cpp` of libFuzzer). In a test, three fuzzers
  that were still reading their corpus continued after Ctrl-C. So the
  script starts each fuzzer in a process group of its own, and it
  sends the signal to each group.
* **A space in a name:** With a space in the name of its corpus, a
  fuzzer reads no input of the corpus, and it keeps none. So the
  script refuses a tree whose name has a space.
* **The corpus first:** A fuzzer reads its whole corpus in one
  process, and it looks at `-max_total_time` only after that. For a
  large corpus this takes some minutes, so a short run lasts that
  long.
* **One process stops at its first finding:** libFuzzer continues
  after a finding only with `-fork`. A run with `JOBS=1` stops there.

**The address sanitizer:** With `SANITIZE=fuzzer,address`, a run also
stops on a read or a write outside its memory, also in the code of C
that the tool calls. The sanitizer keeps the memory that the program
frees, to find a later use of it, so such a run needs much more:

| One pass over 17,000 scripts | Time             | Memory |
|------------------------------|------------------|--------|
| With the sanitizer           | about 30 minutes | 4.6 GB |
| Without it                   | 8 minutes        | 170 MB |

So a process may use 16 GB with the sanitizer, and 2 GB without it
(`-rss_limit_mb`). With the limit of 2 GB, a run with the sanitizer
stops in the middle of that pass with `libFuzzer: out-of-memory`, and
this is no fault of the input that it names.

**The same branches in every process:** Swift orders the elements of a
`Set` and of a `Dictionary` again in each process. Code that goes over
one then takes its branches in another order, so two counts of the
same files differ. The script sets `SWIFT_DETERMINISTIC_HASHING=1` for
every fuzzer:

| Two passes over `containers` | First                | Second               |
|------------------------------|----------------------|----------------------|
| Without the variable         | `cov: 1584 ft: 9461` | `cov: 1587 ft: 9493` |
| With the variable            | `cov: 1579 ft: 9427` | `cov: 1579 ft: 9427` |

#### The corpora and their tree

**A smaller corpus:** A run adds thousands of files to a corpus in an
hour, and every run first reads them all. Most of them reach nothing
that another file does not reach. `make fuzz-merge` keeps the others.
For each target, the script copies the seeds into a new folder,
libFuzzer adds the files of the corpus that reach something more
(`-merge=1`), and the new folder takes the place of the corpus. The
first merge kept 21,718 files of 100,560. One pass over the `scripts`
corpus then took 135 seconds, where it took 450 before.

* A merge takes the seeds as they are in the project now. A run never
  replaces a seed of a corpus, so an old corpus holds old seeds.
* A file that crashes the tool, or that takes too long, is not kept.
  libFuzzer saves it as a finding.
* A second merge keeps about 1% fewer files: what a file reaches
  depends a little on the files that ran before it.
* `make fuzz-merge FUZZ_FROM=~/fuzz/laptop` takes the corpora of
  another tree, for example a copy of the tree of another machine. The
  files that reach something more are added, and the other tree is not
  changed.

**One tree:** Everything that a run makes is in one tree. By default
it is the folder `.build/fuzz` of the project, which `make distclean`
removes:

```
 .build/fuzz/
   swiftpm               the build of the fuzzers
   corpus/<target>       the inputs that libFuzzer keeps between runs
   artifacts/<target>    the findings
   logs                  what libFuzzer printed during a merge
   coverage              the build and the report of `make fuzz-coverage`
```

`OSATOOL_FUZZ_DIR` names another tree. A tree outside the project is
one folder to copy to another machine, without `swiftpm` and
`coverage`:

```sh
make fuzz OSATOOL_FUZZ_DIR=~/fuzz/osatool
```

The data is not in the folder `Fuzz`, beside the sources of the
fuzzers. Xcode watches the folder of an open package, and a run writes
new files to a corpus all the time: the corpora can hold 100,000
files. Xcode does not watch `.build`.

### 10.8 Built-in terminology

The folder `Terminology` holds the two files that people read and
compare:

* `language.json`: the terms of the AppleScript language, from the
  terminology of the system (`OSAGetSysTerminology`);
* `applications.json`: the dictionaries of well-known Apple software, in
  the same format as the file that `terminology learn` saves.

The terminology of the system still lists words of old suites, such as
`ADB address`, `row` and `USB`. The compiler refuses these words, or
reads them as the name of a variable. `Scripts/compiler-words.py` tests
with the compiler every word that a script can use outside a `tell`
block. It removes the words that do not compile back to their code: 168
words of the language, and 3 words of Standard Additions.

The script writes every class, property and enumerator in small
scripts, one word on each line, with no `tell` block. A class or a
property is written in three forms, and an enumerator in the first form
only:

```applescript
set t12 to name                 -- as a value
set t12 to 1 as name            -- as a type
set t12 to every name of x      -- as a class of items
```

The scripts are compiled, never run. The lines that the compiler
refuses are removed one by one. Then the listing of the tool shows what
each word was compiled to. A word is kept only when one of the forms
compiles to its own code:

* **A class or a property:** the code as a class, as a property of
  `it`, as a global, as a type, or as a class of items.
* **An enumerator:** the code as a constant of eight bytes, or the
  instruction of `true` or of `false`.

A few words of Standard Additions are hidden by a word of the language:
`properties` is read as `every property`.

The script also writes each plural name of Standard Additions before
`of`: `set t12 to web pages of x`. A plural name is kept only when the
line compiles to every object of the class. Two names are not kept,
`URLs` and `POSIX files` ([6.5](#65-plural-names)).

The script gives the arguments `-AppleLocale en_US_POSIX` to
`osacompile`, so that dates and numbers are compiled in the same way on
every Mac. `osacompile` also takes these two arguments as files to
compile. So the script creates two empty files with these names.

`Scripts/variable-words.py` asks the compiler which of the words that
are left name a variable ([6.2](#62-a-word-that-names-a-property)). It
writes them into `language.json` as `variable_words`: 115 words. Only
the dictionary of the language has this list. A file that `terminology
learn` reads cannot change it.

`Scripts/dialect-keywords.py` reads the keywords of the language: the
118 texts of the resource `TERM`, number 129, of the dialect
(`TASKeywordHash::Init`). The resource is in the file
`/System/Library/Components/AppleScript.component/Contents/Resources/AppleScript.rsrc`.
The script writes them into `language.json` as `keywords`. The lexer
looks among these words before it looks in a dictionary, so an
application cannot give one of them another meaning
([6.2](#62-a-word-that-names-a-property)). Only the dictionary of the
language has this list. The script calls no tool of Apple.

`Scripts/reserved-words.py` asks the compiler which words need bars to
be a name ([7.4](#74-how-the-source-must-be-written)). It writes them
into `language.json` as `reserved_words`. Only the dictionary of the
language has this list. The script tries every single word of the
dictionaries, and the reserved words of the language, in lower case:

1. It writes each word as `set |word| to 1`, and compiles these lines.
   Then it reads what `osadecompile` prints: `osadecompile` keeps the
   bars only where they are needed.
2. `osadecompile` also removes the bars of a few words that do not
   compile without them
   ([7.3](#73-what-is-known-to-differ-from-apples-tools)). So the
   script also compiles each word that was printed without bars in that
   form. It keeps the word when the compiler refuses the line, or makes
   another script than with bars.

The script calls `osacompile` and `osadecompile`, so it runs only with
`OSATOOL_APPLE_TOOLS=1`. `Scripts/update-terminology.sh` does not run
it: run it yourself, with `--write`.

The program does not hold the two files in this form. The tool writes
them as one small file, and the linker copies this file into a section
of the executable file:

```
language.json ────┐
applications.json ┴─ osatool terminology learn --compact --compress ─▶ terminology.sref
terminology.sref ─── ld -sectcreate __DATA_CONST __sref ─▶ section (__DATA_CONST,__sref)
```

`terminology.sref` is one terminology file: JSON on one line, as a zlib
stream. It is about 60 KB for 500 KB of JSON. The first time that the
program needs the terminology, it reads its own section and expands it.
To see what a build holds:

```sh
otool -s __DATA_CONST __sref .build/release/osatool | head
```

* `Scripts/embed-terminology.sh` makes `terminology.sref` again. Run it
  after a change to one of the two JSON files. Until you run it, a test
  fails.
* `Scripts/update-terminology.sh` makes `applications.json` again from
  the system files that `Terminology/sources.txt` lists, and then it
  runs the first script. With `OSATOOL_APPLE_TOOLS=1`, it also runs
  `Scripts/compiler-words.py` and `Scripts/variable-words.py`, which
  need `osacompile`. Without this variable, run these two scripts
  yourself. Then run the tests: a new system can change the name of a
  term.

The linker flag is in `Package.swift`. SwiftPM calls it an unsafe flag.
This is acceptable for a tool that is built from its own package.

### 10.9 How `tree` works

`osatool tree` prints what each byte of a file is. It does not use the
parser of the tool. It reads the file as the template for Hex Fiend
does, `Templates/AppleScript Compiled.tcl`, and prints the tree that
Hex Fiend would show. The template is a script of Tcl, and the tool
has it a second time, in Swift:

```
 bytes ──▶ the template, in Swift ──▶ tree ──▶ text or JSON
```

```
00000000      4  Magic: Fasd
00000004      4  Magic: UAS
00000008      4  Version: 1.10
0000000c      4  Second version: 1.10
00000010  12693  Root: value block #0: class 15 (script)
00000010      1    Kind: 14 (value block)
00000011      2    Reference: 0
00000013      2    Size: 4
00000015      1    Class: 15 (script)
00000016      8    References: 4
00000016      2      [1] name: #-1
000031a5      1  Padding: 00
```

A line of the tree is a section, which holds other lines, or an entry.
The text has one line for each of them:

* The line starts with the bytes of the file that it shows: the place
  of the first one, in hexadecimal, and how many they are. A section
  shows the bytes from the first to the last one of its lines. A line
  that shows no byte has spaces there: a `Note`, for example.
* Then come the name of the line and what the template says of it. The
  lines of a section are under it, two spaces to the right.
* An entry that the template says nothing of has its first 12 bytes.

`--json` writes the same tree for a program:

| Key              | What it is                                                                |
|------------------|---------------------------------------------------------------------------|
| `schema_version` | 1                                                                         |
| `tree`           | the lines at the top of the tree                                          |
| `label`          | the name of a line                                                        |
| `value`          | what the template says of the line; left out when it says nothing         |
| `offset`, `size` | the bytes that the line shows; left out for a line that shows no byte     |
| `collapsed`      | `true` for a section that the template asks to show closed                |
| `children`       | the lines of a section, also when it holds none; an entry has no such key |

With `--all`, the document has `schema_version` and `scripts`. Each
script has its `name` and its `tree`
([1.8](#18-what-holds-a-script)).

* **A second reader:** The template reads a file object after object,
  as the loader of the system does. It shares no code with the parser
  of the tool: it is written from the file of Tcl, line by line. So
  `tree` shows a file that `decompile` and `disassemble` refuse, and it
  says where the reading stops.
* **No Tcl:** The tool once ran the file of Tcl itself, on the Tcl of
  the system, which Hex Fiend uses too. That Tcl is deprecated, and a
  system can come without it. The App Store refuses a program that
  names one of its functions, also when the program links it weakly:
  Script Decompiler app was refused for it. So the library links no
  Tcl, and the tree needs nothing of the system.
* **The template in two languages:**
  `Sources/OSAToolbox/CompiledScriptTemplate.swift` is the file of Tcl
  in Swift. Each function is one `proc` of the file, with the same name,
  in the same order, and its lines follow the lines of the `proc`. A
  change of one text is made in the other too. The tests run the file
  of Tcl with `tclsh`, and compare the two trees line by line
  ([10.6](#106-tests)): they are what keeps the two texts together.
* **The commands of Hex Fiend:** Hex Fiend gives a template the commands
  that read the file and that add lines to the tree. These commands are
  in the application, not in a library.
  `Sources/OSAToolbox/TemplateCommands.swift` has them again, in Swift.
  They follow the source of Hex Fiend. Only the commands that the
  template uses are there.
* **What Tcl does with a value:** Some texts of the tree are made by
  Tcl, not by the template, and Swift would write them another way.
  `Sources/OSAToolbox/TemplateTcl.swift` writes them as the Tcl of Hex
  Fiend (8.5) does:

  | Value                       | Tcl 8.5                                 | Swift                     |
  |-----------------------------|-----------------------------------------|---------------------------|
  | the real number 10000       | `10000.0`                               | `10000.0`                 |
  | the real number 1e300       | `1e+300`                                | `1e+300`                  |
  | 1099514114116857.25         | `1099514114116857.3`: the digit above   | `…857.2`: the even digit  |
  | 2^-1018                     | `3.560118173611523e-307`: a mistake     | `3.5601181736115222e-307` |
  | a number of 16 bytes        | all of its digits                       | no such number            |
  | the small letter of `İ`     | `i`, one letter                         | `i̇`, two characters       |
  | the small letter of `Ꙁ`     | `Ꙁ`: its table does not know the letter | `ꙁ`                       |
  | the byte `ff` read as UTF-8 | the character U+00FF                    | U+FFFD                    |

  The table of small letters was read from `/usr/bin/tclsh`, one
  character at a time, with its mistakes: the small letter of the
  Kelvin sign is U+206B there.
* **Limits:** The template stops when the tree has more than 2,000,000
  lines. It reads the file once, so its time grows with the file. One
  part grows faster: the digits of a whole number that has all the
  bytes of a data block. That part stops after 30 seconds, as a
  template stopped on Tcl. The template calls itself for each object
  inside an object, down to 1,024 objects: it runs on the large stack
  of the other commands. The tree is as deep. The code that prints it,
  and that frees it, does not call itself for each section.
* **A file that is not read to its end:** The template then ends the
  tree with an `Error` entry. The tool prints the tree with what was
  read, writes the error to standard error, and ends with the status 1.
  A file that is not a compiled script has a short tree:

  ```
  00000000  4  Magic: hell
               Error: the magic is not Fasd, near offset 4
  ```

* **A text of the file:** A name or a value can be text of the file. It
  is written on one line. A character that is not shown as it is has a
  mark, and so has a line feed: `«U+000A»`
  ([5.7](#57-characters-that-hide-text)). The JSON form has the text as
  the template wrote it: a program reads it.
* **Colours:** In a terminal, the tree has the colours of the source
  and of the listing. The template gives only text, so the kinds are
  read from the text of each line (`TemplateSyntax`): the kind of an
  object is a keyword, the name of a class is a type, a text of the
  file is a string. The place and the number of the bytes are comments.
* **The library:** `templateTree(_:)`, in `Sources/OSAToolbox`, makes
  the tree, and `TemplateTree` writes it as text or as JSON. The tree is
  public: Script Decompiler app shows it. So are `TemplateSyntax` and
  `TemplateTree.preview(of:in:)`, which it draws its lines with. Its
  text and its JSON have the access level `package`.

### 10.10 Where to look

| Subject                                     | Source                                                                                                                                                                  | Tests                                                                                                    |
|---------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------|
| the format of the file                      | `Sources/FAS/Parser.swift`                                                                                                                                              | `Tests/FASTests`                                                                                         |
| tables, functions, script objects           | `Sources/Model/Model.swift`                                                                                                                                             | `Tests/ModelTests`                                                                                       |
| the instructions                            | `Sources/Bytecode/Opcode.swift`                                                                                                                                         | `Tests/BytecodeTests`                                                                                    |
| the shape of compiled code                  | `Sources/ControlFlow/Shape.swift`                                                                                                                                       | `Tests/ControlFlowTests/ShapeTests.swift`                                                                |
| what the code can reach, and the frames     | `Sources/ControlFlow/Graph.swift`, `Frames.swift`                                                                                                                       | `Tests/ControlFlowTests/GraphTests.swift`                                                                |
| the stack                                   | `Sources/ControlFlow/Stack.swift`, `StackPaths.swift`, `StackRules.swift`                                                                                               | `Tests/ControlFlowTests/StackTests.swift`                                                                |
| statements from instructions                | `Sources/Decompilation/Instructions.swift`                                                                                                                              | `Tests/DecompilationTests`                                                                               |
| names, script objects, the `global` line    | `Sources/Decompilation/VariableNames.swift`, `TableEntries.swift`, `GlobalAndLocalLines.swift`                                                                          | `Tests/DecompilationTests/ForgeryTests.swift`                                                            |
| parameters, names stored as codes           | `Sources/Decompilation/HandlerSignature.swift`                                                                                                                          | `Tests/DecompilationTests/HandlerHeaderTests.swift`                                                      |
| where a word stands, and how it is printed  | `Sources/AST/FormatExpressions.swift` (`keyword`, `variable`), `Sources/Terminology/Registry.swift` (`variableWord`, `isNotClassWord`)                                  | `Tests/ASTTests/FormatTests.swift`, `Tests/TerminologyTests/RegistryTests.swift`                         |
| a word that is read with the word before it | `Sources/AST/FormatWords.swift` (`readable`), `Sources/Terminology/Registry.swift` (`readsLonger`)                                                                      | `Tests/ASTTests/WordAfterWordFormatTests.swift`                                                          |
| the second code of a word                   | `Sources/Terminology/SDEF.swift`, `Registry.swift` (`secondCodes`, `isNotEnumeratorWord`)                                                                               | `Tests/TerminologyTests/SecondCodeTests.swift`                                                           |
| values, aliases, creator codes              | `Sources/Decompilation/Literal.swift`                                                                                                                                   | `Tests/DecompilationTests/LiteralTests.swift`                                                            |
| loaders and carried scripts                 | `Sources/OSAToolbox/Decompile.swift`                                                                                                                                    | `Tests/OSAToolboxTests/LoaderTests.swift`                                                                |
| facts about the compiler, as small scripts  | `Tests/testdata/probes`                                                                                                                                                 | `Tests/OSAToolboxTests/ProbeTests.swift`                                                                 |
| code made at random                         | `Fuzz/BytecodeFuzzTarget.swift`                                                                                                                                         | `Scripts/fuzz.sh bytecode`                                                                               |
| a JXA file                                  | `Sources/FAS/JXA.swift`                                                                                                                                                 | `Tests/FASTests`                                                                                         |
| a resource fork, AppleDouble, MacBinary     | `Sources/Forks`                                                                                                                                                         | `Tests/ForksTests`                                                                                       |
| a script inside other data                  | `Sources/FAS/Find.swift`                                                                                                                                                | `Tests/FASTests/FindTests.swift`                                                                         |
| the scripts of a file or of a folder        | `Sources/OSAToolbox/ScriptContainer.swift`                                                                                                                              | `Tests/OSAToolboxTests/ScriptContainerTests.swift`, `ContainerCommandTests.swift`                        |
| the walk of a folder and its readers        | `Sources/Extensions/FolderWalk.swift`, `Sources/OSAToolbox/FolderReaders.swift`                                                                                         | `Tests/ExtensionsTests/FolderWalkTests.swift`, `Tests/OSAToolboxTests/FolderReadersTests.swift`          |
| files made at random that hold a script     | `Fuzz/ContainersFuzzTarget.swift`                                                                                                                                       | `Scripts/fuzz.sh containers`, `Tests/OSAToolboxTests/ContainerFuzzTests.swift`                           |
| texts made at random                        | `Fuzz/SourcesFuzzTarget.swift`                                                                                                                                          |                                                                                                          |
| the source printer                          | `Sources/AST/Format.swift` and the files beside it                                                                                                                      | `Tests/ASTTests`                                                                                         |
| the kind of each word, and the colours      | `Sources/OSAToolbox/SourceToken.swift`, `JavaScriptLexer.swift`, `HiddenCharacter.swift`, `Sources/osatool/Colors.swift`                                                | `Tests/OSAToolboxTests/SourceTokenTests.swift`, `HiddenCharacterTests.swift`                             |
| the `strings` pass                          | `Sources/Passes/Strings.swift`, `StringDecoders.swift`                                                                                                                  | `Tests/PassesTests`                                                                                      |
| codes and words                             | `Sources/Terminology`                                                                                                                                                   | `Tests/TerminologyTests`                                                                                 |
| the tree of a file, text and JSON           | `Sources/OSAToolbox/CompiledScriptTemplate.swift`, `TemplateCommands.swift`, `TemplateTcl.swift`, `TemplateTree.swift`, `TemplateListing.swift`, `TemplateSyntax.swift` | `Tests/OSAToolboxTests/TemplateTreeTests.swift`, `TemplateTclTests.swift`, `HexFiendTemplateTests.swift` |
| the listing, text and JSON                  | `Sources/OSAToolbox/Disassembly.swift`                                                                                                                                  | `Tests/OSAToolboxTests`                                                                                  |
| where the code of a statement is            | `Sources/OSAToolbox/CodePlace.swift`                                                                                                                                    | `Tests/OSAToolboxTests/CodePlaceTests.swift`                                                             |
| the kind of each word of a source text      | `Sources/OSAToolbox/SourceTextTokens.swift`, `AppleScriptLexer.swift`, `Sources/Terminology/SourceWords.swift`                                                          | `Tests/OSAToolboxTests/SourceTextTokensTests.swift`, `AppleScriptLexerTests.swift`                       |
| the text that a file wraps                  | `Sources/OSAToolbox/WrappedText.swift`                                                                                                                                  | `Tests/OSAToolboxTests/WrappedTextTests.swift`                                                           |
| the commands                                | `Sources/osatool`                                                                                                                                                       | `Tests/OSAToolboxTests/CommandLineTests.swift`                                                           |

The comments in these sources give more details than this document. For
each fact, they name the function of the system.

[README]: README.md
[Red Canary's analysis of Atomic Stealer]: https://redcanary.com/blog/threat-intelligence/intelligence-insights-march-2026/
[SentinelOne's analysis of XCSSET]: https://www.sentinelone.com/blog/xcsset-malware-update-macos-threat-actors-prepare-for-life-without-python/
[GitHub test]: https://github.com/melomac/osatool/actions/workflows/test.yml "GitHub: melomac/osatool test action"
[libFuzzer]: https://llvm.org/docs/LibFuzzer.html "libFuzzer – a library for coverage-guided fuzz testing"
[IDA Pro]: https://hex-rays.com/ida-pro "IDA turns any binary into readable code you can explore, debug and automate"
[ida-mcp]: https://docs.hex-rays.com/add-ons/mcp "The official IDA MCP Server connects humans and AI agents to work on IDA databases simultaneously"
