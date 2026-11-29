internal import Foundation
internal import IndexStoreSupport

/// The iOS Simulator platform, SDK and compiler of the selected Xcode, as helpers built for the simulator need them.
struct SimulatorToolchain: Sendable {
    let platform: String
    let sdk: String
    /// `swiftc --version`: part of a helper's cache key.
    let compiler: String
    var frameworks: String { platform + "/Developer/Library/Frameworks" }
    var libraries: String { platform + "/Developer/usr/lib" }

    static func resolve(executor: some ProcessExecutor, directory: String) async throws -> SimulatorToolchain {
        func query(_ arguments: [String]) async throws -> String {
            try await HelperCache.xcrun(
                ["--sdk", "iphonesimulator"] + arguments,
                executor: executor,
                directory: directory
            )
        }
        return SimulatorToolchain(
            platform: try await query(["--show-sdk-platform-path"]),
            sdk: try await query(["--show-sdk-path"]),
            compiler: try await query(["swiftc", "--version"])
        )
    }
}

/// Builds the simulator test helper once per toolchain into the build directory (kept across runs with a
/// persistent workspace or `--build-directory`).
enum SimulatorHelper {
    struct Built: Sendable {
        let helper: String
        let simctl: String
        let frameworks: String
        let libraries: String
        let platforms: String
    }

    static func build(into directory: String, executor: some ProcessExecutor, logs: String) async throws -> Built {
        let toolchain = try await SimulatorToolchain.resolve(executor: executor, directory: directory)
        let (platform, sdk, compiler) = (toolchain.platform, toolchain.sdk, toolchain.compiler)
        let resolvedSimctl = try? await HelperCache.xcrun(
            ["--find", "simctl"],
            executor: executor,
            directory: directory
        )
        let simctl = resolvedSimctl.flatMap { BinaryTrustChecker.isTrusted(at: $0) ? $0 : nil } ?? "/usr/bin/xcrun"
        let frameworks = platform + "/Developer/Library/Frameworks"
        let helper = try await HelperCache.helper(
            name: "simulator-helper",
            label: "simulator test helper",
            source: simulatorHelperSource,
            compiler: compiler,
            directory: directory,
            executor: executor,
            logs: logs
        ) { source, output, architecture in
            [
                "--sdk", "iphonesimulator", "swiftc", "-parse-as-library", "-swift-version", "5", "-O",
                "-target", "\(architecture)-apple-ios17.0-simulator", "-sdk", sdk, source,
                "-o", output, "-F", frameworks, "-Xlinker", "-framework", "-Xlinker", "XCTest",
                "-Xlinker", "-framework", "-Xlinker", "Testing", "-Xlinker", "-rpath", "-Xlinker", frameworks,
            ]
        }
        return Built(
            helper: helper,
            simctl: simctl,
            frameworks: frameworks,
            libraries: platform + "/Developer/usr/lib",
            platforms: (platform as NSString).deletingLastPathComponent
        )
    }
}
