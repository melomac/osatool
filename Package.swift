// swift-tools-version: 6.4
import PackageDescription

// Two products:
//
//   OSAToolbox   the library: decompile and disassemble compiled scripts
//   osatool      the command line tool, made with the library
//
// Targets, from the file format up to the command line tool:
//
//   Extensions      helpers on Swift types, the error and diagnostic types
//   Forks           reader of a resource file, and of an AppleDouble or MacBinary file that holds a resource fork
//   FAS             parser of the compiled script format, reader of a JXA script
//   Bytecode        opcode table and instruction decoder
//   ControlFlow     where the code of a function leads, what is on its stack, and whether a compiler wrote it
//   Model           function tables of a script (one file: Sources/Model.swift)
//   Terminology     codes -> words, and the dictionaries linked in as a section
//   AST             syntax tree and source printer
//   Passes          tree transformations
//   Decompilation   bytecode -> syntax tree
//   OSAToolbox      the public face of the library: the only target with `public`
//                   (its folder is Sources/Toolbox)
//   osatool         the executable: the commands, with ArgumentParser
//
// A target is a folder under Sources. A target of one file is that file,
// beside the folders.

// A target of one file sits in the folder of all the others, and must
// say that their folders are not its own.
let sourceFolders = [
    "Extensions", "Forks", "FAS", "Bytecode", "ControlFlow", "Terminology", "AST", "Passes", "Decompilation", "Toolbox", "osatool",
]
let testFolders = [
    "ExtensionsTests", "ForksTests", "FASTests", "BytecodeTests", "ControlFlowTests", "ModelTests", "TerminologyTests", "ASTTests",
    "PassesTests", "DecompilationTests", "ToolboxTests", "testdata",
]

let package = Package(
    name: "osatool",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "OSAToolbox", targets: ["OSAToolbox"]),
        .executable(name: "osatool", targets: ["osatool"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.0"),
    ],
    targets: [
        .target(name: "Extensions", swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(name: "Forks", dependencies: ["Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(name: "FAS", dependencies: ["Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(name: "Bytecode", dependencies: ["Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(name: "ControlFlow", dependencies: ["Bytecode", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(
            name: "Model", dependencies: ["FAS", "Extensions"],
            path: "Sources", exclude: sourceFolders, sources: ["Model.swift"], swiftSettings: [
                .strictMemorySafety(),
            ],
        ),
        // The linker copies the terminology into the section (__DATA_CONST,__sref)
        // of every program that holds this target: see Bundled.swift.
        .target(
            name: "Terminology",
            dependencies: ["Extensions"],
            swiftSettings: [
                .strictMemorySafety(),
            ],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__DATA_CONST", "-Xlinker", "__sref",
                "-Xlinker", "\(Context.packageDirectory)/Terminology/terminology.sref",
            ])],
        ),
        .target(name: "AST", dependencies: ["Terminology", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(name: "Passes", dependencies: ["AST", "Terminology", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .target(
            name: "Decompilation",
            dependencies: ["AST", "Bytecode", "ControlFlow", "FAS", "Model", "Terminology", "Extensions"],
            swiftSettings: [
                .strictMemorySafety(),
            ],
        ),
        // The linker copies the template for Hex Fiend into the section
        // (__DATA_CONST,__template) of every program that holds this target:
        // see TemplateRun.swift. The template is run by the Tcl of the system,
        // which is linked weakly: a program starts on a system that has none.
        .target(
            name: "OSAToolbox",
            dependencies: ["AST", "Bytecode", "ControlFlow", "Decompilation", "FAS", "Forks", "Model", "Passes", "Terminology", "Extensions"],
            path: "Sources/Toolbox",
            swiftSettings: [
                .strictMemorySafety(),
            ],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__DATA_CONST", "-Xlinker", "__template",
                "-Xlinker", "\(Context.packageDirectory)/Templates/AppleScript Compiled.tcl",
                "-Xlinker", "-weak_framework", "-Xlinker", "Tcl",
            ])],
        ),
        .executableTarget(
            name: "osatool",
            dependencies: [
                "OSAToolbox", "Terminology", "Extensions",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: [
                .strictMemorySafety(),
            ],
        ),

        // Tests. `TestSupport` gives every test target access to Tests/testdata.
        .target(name: "TestSupport", path: "Tests", exclude: testFolders, sources: ["TestData.swift"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "ExtensionsTests", dependencies: ["Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "ForksTests", dependencies: ["Forks", "Extensions", "TestSupport"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "FASTests", dependencies: ["FAS", "Extensions", "TestSupport"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "BytecodeTests", dependencies: ["Bytecode", "Extensions", "TestSupport"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "ControlFlowTests", dependencies: ["ControlFlow", "Bytecode", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "ModelTests", dependencies: ["Model", "FAS", "Extensions", "TestSupport"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "TerminologyTests", dependencies: ["Terminology", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "ASTTests", dependencies: ["AST", "Terminology", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(name: "PassesTests", dependencies: ["Passes", "AST", "Terminology", "Extensions"], swiftSettings: [
            .strictMemorySafety(),
        ]),
        .testTarget(
            name: "DecompilationTests",
            dependencies: ["Decompilation", "AST", "Bytecode", "FAS", "Model", "Terminology", "Extensions"],
            swiftSettings: [
                .strictMemorySafety(),
            ],
        ),
        // The tests of the library and of the commands of the tool.
        .testTarget(
            name: "ToolboxTests",
            dependencies: [
                "OSAToolbox", "osatool", "AST", "Bytecode", "ControlFlow", "Decompilation", "FAS", "Forks", "Model", "Terminology", "Extensions",
                "TestSupport",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: [
                .strictMemorySafety(),
            ],
        ),
    ],
)

// The four libFuzzer targets: one for compiled scripts, one for the code
// of one function, one for the terminology files that `learn` reads, one
// for the files that hold a script. A target has no `main` of its own
// (libFuzzer brings it), so it links only with `-sanitize=fuzzer`. They are
// added only when the environment variable OSATOOL_FUZZ is set; a normal
// build never sees them. Use Scripts/fuzz.sh, which sets the variable and
// the compiler flags.
if Context.environment["OSATOOL_FUZZ"] != nil {
    // Each target is one file of the folder Fuzz. The rest is data.
    let fuzzData = [
        "osatool.dict", "bytecode.dict", "terminology.dict", "containers.dict",
        "corpus", "corpus-bytecode", "corpus-terminology", "corpus-containers", "artifacts",
    ]
    package.products.append(.executable(name: "osatool-fuzz", targets: ["osatool-fuzz"]))
    package.targets.append(.executableTarget(
        name: "osatool-fuzz",
        dependencies: ["OSAToolbox"],
        path: "Fuzz",
        exclude: fuzzData + ["BytecodeFuzzTarget.swift", "TerminologyFuzzTarget.swift", "ContainerFuzzTarget.swift"],
        sources: ["FuzzTarget.swift"],
        swiftSettings: [.unsafeFlags(["-parse-as-library"]), .strictMemorySafety()],
    ))
    package.products.append(.executable(name: "osatool-fuzz-bytecode", targets: ["osatool-fuzz-bytecode"]))
    package.targets.append(.executableTarget(
        name: "osatool-fuzz-bytecode",
        dependencies: ["AST", "Bytecode", "ControlFlow", "Decompilation", "Extensions", "FAS", "Model", "OSAToolbox", "Passes", "Terminology"],
        path: "Fuzz",
        exclude: fuzzData + ["FuzzTarget.swift", "TerminologyFuzzTarget.swift", "ContainerFuzzTarget.swift"],
        sources: ["BytecodeFuzzTarget.swift"],
        swiftSettings: [.unsafeFlags(["-parse-as-library"]), .strictMemorySafety()],
    ))
    package.products.append(.executable(name: "osatool-fuzz-terminology", targets: ["osatool-fuzz-terminology"]))
    package.targets.append(.executableTarget(
        name: "osatool-fuzz-terminology",
        dependencies: ["Terminology", "Extensions"],
        path: "Fuzz",
        exclude: fuzzData + ["FuzzTarget.swift", "BytecodeFuzzTarget.swift", "ContainerFuzzTarget.swift"],
        sources: ["TerminologyFuzzTarget.swift"],
        swiftSettings: [.unsafeFlags(["-parse-as-library"]), .strictMemorySafety()],
    ))
    package.products.append(.executable(name: "osatool-fuzz-containers", targets: ["osatool-fuzz-containers"]))
    package.targets.append(.executableTarget(
        name: "osatool-fuzz-containers",
        dependencies: ["OSAToolbox", "FAS", "Forks", "Extensions"],
        path: "Fuzz",
        exclude: fuzzData + ["FuzzTarget.swift", "BytecodeFuzzTarget.swift", "TerminologyFuzzTarget.swift"],
        sources: ["ContainerFuzzTarget.swift"],
        swiftSettings: [.unsafeFlags(["-parse-as-library"]), .strictMemorySafety()],
    ))
}
