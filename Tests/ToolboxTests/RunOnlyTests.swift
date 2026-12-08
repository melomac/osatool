import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/** A script that was saved as run-only is told from one that keeps its source text. */
@Test func `the result tells a run-only script`() throws {
    #expect(try decompile(TestData.bytes("comments/run_only_script_object.scpt")).isRunOnly)
    #expect(try !decompile(TestData.bytes("comments/positions.scpt")).isRunOnly)
    // A JavaScript for Automation script is its source text, also when it was saved as run-only.
    #expect(try !decompile(TestData.bytes("jxa/hello.scpt")).isRunOnly)
    #expect(try !decompile(TestData.bytes("jxa/hello-run-only.scpt")).isRunOnly)
}
