/**
 The largest text that the tool makes for an input of `count` bytes:
 512 times the input, and 1 MiB more.

 The time and the memory of the tool stay in proportion to the size
 of the file (`INTERNALS.md` 10.5). This number is that promise for a
 source, a listing and a tree. The tool itself does not use it. The
 fuzz target `scripts` and the table of forged scripts check it on
 each input (`INTERNALS.md` 10.7): an input that breaks the promise is
 then a finding at once, not after the 10 seconds that a fuzzer waits.

 The limit is above what the tool makes for the 9,794 inputs that the
 `scripts` fuzzer kept on 2026-12-31:

 ```
 source             556 times the input at most    1.6 MB for 2.8 KB
 listing             72 times
 listing as JSON    202 times
 tree as JSON       124 times
 ```
 */
package func largestOutput(for count: Int) -> Int {
    512 * count + (1 << 20)
}
