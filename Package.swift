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
        .package(url: "https://github.com/g-cqd/Aemi.git", revision: "6fedd6afa051a1f3fc4d0f1a5ec95e7ea543fd14"),
        .package(url: "https://github.com/g-cqd/AemiHTML.git", revision: "3d70d840a7041b3696f3210ff4f324b2c96a1d42"),
        .package(url: "https://github.com/g-cqd/AemiJSON.git", revision: "5acfd04534fce6244dbd98ad218ec90436f164e7"),
        // Tests match text with AemiRegex's linear-time engine, never Swift Regex (NoSwiftRegexTests).
        .package(url: "https://github.com/g-cqd/AemiRegex.git", revision: "bfe329aea0d7670ebfa3c29bc825500bfbc4f82e"),
        .package(
            url: "https://github.com/g-cqd/AemiProtobuf.git",
            revision: "ac3d44fb2f84e295b4ff9850480868ed69feeeeb"
        ),
        .package(
            url: "https://github.com/g-cqd/AemiMCP.git",
            revision: "17e743d0f725a8b112d791c15a64300d9601ff09",
            traits: []
        ),
        .package(url: "https://github.com/g-cqd/AnalyzerKit.git", revision: "03decd25999dafa7a4199388ffb9bf115724ee2e"),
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
                .product(name: "AemiText", package: "Aemi"),
                .product(name: "AemiXML", package: "AemiHTML"),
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
                .product(name: "AemiIO", package: "Aemi"),
                .product(name: "AemiKernel", package: "Aemi"),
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
