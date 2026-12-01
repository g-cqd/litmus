// swift-tools-version: 6.4
import PackageDescription

let strict: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .strictMemorySafety(),
]
let package = Package(
    name: "litmus",
    platforms: [.macOS("15.6")],
    products: [
        .library(name: "LitmusCore", targets: ["LitmusCore"]), .executable(name: "litmus", targets: ["litmus"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
        .package(url: "https://github.com/g-cqd/Aemi.git", revision: "cc43d16f858ec46e56cebfdd16f782ba773577e6"),
        .package(url: "https://github.com/g-cqd/AemiJSON.git", revision: "6a621cbf668535038373e5f41f7bcb280d168353"),
        // Tests match text with AemiRegex's linear-time engine, never Swift Regex (NoSwiftRegexTests).
        .package(url: "https://github.com/g-cqd/AemiRegex.git", revision: "e6fc40def6ce707c29b3e6cb7d9d2866990c8168"),
        .package(
            url: "https://github.com/g-cqd/AemiProtobuf.git",
            revision: "25b8feb644c12535fa01743ec41f5a5d132da189"
        ),
        .package(
            url: "https://github.com/g-cqd/AemiMCP.git",
            revision: "6f4693dbfd2de6fdebecf1f6d50a8a10d3fbcde9",
            traits: []
        ),
        .package(url: "https://github.com/g-cqd/AnalyzerKit.git", revision: "ea1323638e6440c9518464ea3b73859fea24b0e4"),
    ],
    targets: [
        .target(
            name: "LitmusCore",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftOperators", package: "swift-syntax"),
                .product(name: "AemiKernel", package: "Aemi"),
                .product(name: "AemiFileSystem", package: "Aemi"),
                .product(name: "AemiIO", package: "Aemi"),
                .product(name: "AemiRuntime", package: "Aemi"),
                .product(name: "AemiMetrics", package: "Aemi"),
                .product(name: "AemiDigest", package: "Aemi"),
                .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiMCP", package: "AemiMCP"),
                .product(name: "AemiProtobufCore", package: "AemiProtobuf"),
                .product(name: "AemiProtobuf", package: "AemiProtobuf"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "Suppression", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "AnalyzerConfiguration", package: "AnalyzerKit"),
                .product(name: "IndexStoreSupport", package: "AnalyzerKit"),
                .product(name: "SwiftIfConfig", package: "swift-syntax"),
            ],
            swiftSettings: strict
        ),
        .executableTarget(
            name: "litmus",
            dependencies: [
                "LitmusCore", .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "AemiMCP", package: "AemiMCP"), .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AnalyzerCLI", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "LitmusCoreTests",
            dependencies: [
                "LitmusCore", .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "AemiMCP", package: "AemiMCP"), .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"), .product(name: "AemiRuntime", package: "Aemi"),
                .product(name: "AemiRegex", package: "AemiRegex"),
            ],
            swiftSettings: strict
        ),
    ],
    swiftLanguageModes: [.v6]
)
