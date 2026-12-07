import Foundation
import Testing

@testable import LitmusCore

/// The direct harness gives a test bundle the frameworks `swift test` gives it. Litmus gave only the platform's public
/// frameworks; XCTest's support library loads XCTestCore from the private ones, and on the benchmark's runner (Xcode 26.6)
/// every bundle whose tests use XCTest failed to load, so TripKit's unmutated suite trapped and none of its mutants ran
/// (2026-12-07). This Mac's toolchain finds XCTestCore through the bundle's rpaths either way, so the check is against
/// what `swift test` itself sets.
@Suite("The frameworks a test bundle loads are those swift test gives it")
struct TestFrameworkPathTests {
    private static func run(_ arguments: [String], in directory: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        // Without what this test's own run was given: `swift test` adds to an inherited path (CI's runner, 2026-12-07).
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DYLD_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    @Test(.timeLimit(.minutes(10)))
    func `the framework search path is swift test's, the platform's public and private frameworks`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("litmus-dyld-\(UUID().uuidString)")
            .path
        defer { try? FileManager.default.removeItem(atPath: root) }
        let files = [
            "Package.swift": """
            // swift-tools-version: 6.0
            import PackageDescription
            let package = Package(name: "P", targets: [.testTarget(name: "PTests")])
            """,
            "Tests/PTests/PTests.swift": """
            import Foundation
            import XCTest
            final class PTests: XCTestCase {
                func testPath() { print("FRAMEWORKS=" + (ProcessInfo.processInfo.environment["DYLD_FRAMEWORK_PATH"] ?? "")) }
            }
            """,
        ]
        for (path, text) in files {
            let url = URL(fileURLWithPath: root + "/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: url)
        }
        // Off the cooperative pool: swift test takes a while, and a test holding one of its threads that long starves the
        // others (the FIFO tests timed out behind it on CI's three-core runner).
        let output = try await offPool { Result { try Self.run(["swift", "test"], in: root) } }.get()
        let line = try #require(output.split(separator: "\n").first { $0.hasPrefix("FRAMEWORKS=") }, "\(output)")
        let fromSwiftTest = String(line.dropFirst("FRAMEWORKS=".count))
        let platform = try await offPool { Result { try Self.run(["xcrun", "--show-sdk-platform-path"], in: root) } }
            .get()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fromLitmus = SwiftPMDirectHarness<BoundedExecutor>.Toolchain.frameworkSearchPath(platform: platform)
        #expect(fromLitmus == fromSwiftTest)
        #expect(fromLitmus.contains("/Developer/Library/PrivateFrameworks"))
    }
}
