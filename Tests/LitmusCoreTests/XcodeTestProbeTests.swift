import Foundation
import Testing

@testable import LitmusCore

/// Per-test reach under `xcodebuild`: the probe's records, the units they name, and what the harness hands it.
@Suite struct XcodeTestProbeTests {
    /// An `.xctestrun` (format 2) with a package bundle, an app-hosted bundle whose module is not its target's name,
    /// and a UI test bundle.
    static var plist: [String: Any] {
        [
            "__xctestrun_metadata__": ["FormatVersion": 2],
            "TestConfigurations": [
                [
                    "TestTargets": [
                        [
                            "BlueprintName": "KitTests",
                            "ProductModuleName": "KitTests",
                            "TestBundlePath": "__TESTROOT__/Debug-iphonesimulator/KitTests.xctest",
                            "EnvironmentVariables": ["DYLD_INSERT_LIBRARIES": "/usr/lib/libRPAC.dylib"],
                        ],
                        [
                            "BlueprintName": "ShareUnitTests",
                            "ProductModuleName": "Share_Unit_Tests",
                            "TestBundlePath": "__TESTHOST__/PlugIns/ShareUnitTests.xctest",
                            "TestingEnvironmentVariables": [
                                "DYLD_INSERT_LIBRARIES":
                                    "__TESTHOST__/Frameworks/libXCTestBundleInject.dylib:/usr/lib/libRPAC.dylib"
                            ],
                        ],
                        [
                            "BlueprintName": "AppUITests",
                            "ProductModuleName": "AppUITests",
                            "TestBundlePath": "__TESTROOT__/Debug-iphonesimulator/AppUITests.xctest",
                            "IsUITestBundle": true,
                            "UITargetAppEnvironmentVariables": ["KEEP": "1"],
                        ],
                    ]
                ]
            ],
        ]
    }

    @Test func `targets are found by module and by bundle, and map to the name -only-testing takes`() {
        let names = TestTargetNames.of(Self.plist)
        #expect(
            names.byModule == [
                "KitTests": "KitTests", "Share_Unit_Tests": "ShareUnitTests", "AppUITests": "AppUITests",
            ]
        )
        #expect(names.byBundle["ShareUnitTests.xctest"] == "ShareUnitTests")
        #expect(names.byBundle["KitTests.xctest"] == "KitTests")
    }

    @Test func `a record names the outermost suite, or a top-level test, of its target`() {
        let names = TestTargetNames.of(Self.plist)
        let sep = "\u{1F}"
        // Swift Testing: the module, then `Test.ID.nameComponents`.
        #expect(
            XcodeTestProbe.unit("MKitTests\(sep)Outer\(sep)Inner\(sep)nested()", targets: names) == "KitTests/Outer"
        )
        #expect(XcodeTestProbe.unit("MKitTests\(sep)one()", targets: names) == "KitTests/one()")
        #expect(
            XcodeTestProbe.unit("MShare_Unit_Tests\(sep)LoginTests\(sep)a()", targets: names)
                == "ShareUnitTests/LoginTests"
        )
        // XCTest: the bundle's file name, then XCTest's identifier components.
        #expect(
            XcodeTestProbe.unit("BShareUnitTests.xctest\(sep)PricingTests\(sep)testTotal", targets: names)
                == "ShareUnitTests/PricingTests"
        )
        // A name with a slash stays one component.
        #expect(XcodeTestProbe.unit("MKitTests\(sep)`a/b`()", targets: names) == "KitTests/`a/b`()")
        // Unknown scopes and malformed records name no unit.
        #expect(XcodeTestProbe.unit("MOther\(sep)Suite\(sep)t()", targets: names) == nil)
        #expect(XcodeTestProbe.unit("XKitTests\(sep)Suite", targets: names) == nil)
        #expect(XcodeTestProbe.unit("MKitTests", targets: names) == nil)
        #expect(XcodeTestProbe.unit("MKitTests\(sep)", targets: names) == nil)
    }

    @Test func `a trace gives each mutant its units; a reach outside any known test is outside`() {
        let names = TestTargetNames.of(Self.plist)
        let lines = [
            #"{"litmusReach":"0123456789abcdef","test":"MKitTests\u001fClampTests\u001fbelow()"}"#,
            #"{"litmusReach":"0123456789abcdef","test":"BShareUnitTests.xctest\u001fPricingTests\u001ftestTotal"}"#,
            #"{"litmusReach":"0123456789abcdef","test":"MKitTests\u001fClampTests\u001fabove()"}"#,
            #"{"litmusReach":"fedcba9876543210"}"#,
            #"{"litmusReach":"aaaaaaaaaaaaaaaa","test":"MUnknown\u001fSuite\u001ft()"}"#,
            #"{"litmusReach":"not-an-id","test":"MKitTests\u001fClampTests\u001fx()"}"#,
            "not json",
            "",
        ]
        let trace = TestEvidence.probeTrace(Array(lines.joined(separator: "\n").utf8), targets: names)
        #expect(trace.byMutant == ["0123456789abcdef": ["KitTests/ClampTests", "ShareUnitTests/PricingTests"]])
        #expect(trace.outside == ["fedcba9876543210", "aaaaaaaaaaaaaaaa"])
    }

    @Test func `xcresult units count each test case once, by the unit its identifier names`() throws {
        func testCase(_ path: String, _ result: String, _ seconds: Double, children: String = "") -> String {
            #"{"nodeType":"Test Case","name":"x","result":"\#(result)","durationInSeconds":\#(seconds),"#
                + #""nodeIdentifierURL":"test://com.apple.xcode/App/\#(path)""# + children + "}"
        }
        let arguments = #","children":[{"nodeType":"Arguments","name":"1"},{"nodeType":"Arguments","name":"2"}]"#
        let json =
            #"{"testNodes":[{"nodeType":"Test Plan","name":"App","children":[{"nodeType":"Unit test bundle","name":"KitTests","children":["#
            + testCase("KitTests/one()", "Passed", 0.5) + ","
            + #"{"nodeType":"Test Suite","name":"Outer","children":["#
            + testCase("KitTests/Outer/Inner/nested()", "Passed", 1) + ","
            + testCase("KitTests/Outer/even(value:)", "Passed", 2, children: arguments) + ","
            + testCase("KitTests/Outer/skipped()", "Skipped", 0)
            + "]}]},"
            + #"{"nodeType":"Unit test bundle","name":"ShareUnitTests","children":["#
            + testCase("ShareUnitTests/PricingTests/testTotal", "Failed", 0.25)
            + "]}]}]}"
        let units = try #require(TestEvidence.xcresultUnits(Array(json.utf8)))
        #expect(units.counts["KitTests/one()"] == TestCounts(passed: 1, failed: 0, skipped: 0))
        #expect(units.counts["KitTests/Outer"] == TestCounts(passed: 2, failed: 0, skipped: 1))
        #expect(units.counts["ShareUnitTests/PricingTests"] == TestCounts(passed: 0, failed: 1, skipped: 0))
        #expect(units.nanoseconds["KitTests/Outer"] == 3_000_000_000)
        // A test case with no unit, or an unknown result, makes the counts unusable rather than partial.
        let unknown =
            #"{"testNodes":[{"nodeType":"Test Case","result":"Mystery","nodeIdentifierURL":"test://h/c/T/s/t"}]}"#
        #expect(TestEvidence.xcresultUnits(Array(unknown.utf8)) == nil)
        let bare = #"{"testNodes":[{"nodeType":"Test Case","result":"Passed"}]}"#
        #expect(TestEvidence.xcresultUnits(Array(bare.utf8)) == nil)
    }

    @Test func `a top-level test is its own unit, as -only-testing takes it`() {
        #expect(XcodeResultStream.suite(identifierURL: "test://com.apple.xcode/App/KitTests/one()") == "KitTests/one()")
        #expect(
            XcodeResultStream.suite(identifierURL: "test://com.apple.xcode/App/KitTests/Outer/t()?args=1")
                == "KitTests/Outer"
        )
        #expect(XcodeResultStream.suite(identifierURL: "test://com.apple.xcode/App/KitTests") == nil)
    }

    @Test func `the probe joins the libraries a test process already inserts, and leaves UI target apps alone`() throws
    {
        let (patched, count) = try XcodeHarness<BoundedExecutor>.patchTestRunPlist(
            Self.plist,
            injected: ["LITMUS_TEST_TRACE": "/t/trace"],
            products: "/P",
            insert: "/cache/probe"
        )
        #expect(count == 3)
        let configurations = try #require((patched as? [String: Any])?["TestConfigurations"] as? [[String: Any]])
        let targets = try #require(configurations.first?["TestTargets"] as? [[String: Any]])
        func testing(_ index: Int) -> [String: String] {
            targets[index]["TestingEnvironmentVariables"] as? [String: String] ?? [:]
        }
        // No inserted library of its own: the bundle's environment's list, then the probe.
        #expect(testing(0)["DYLD_INSERT_LIBRARIES"] == "/usr/lib/libRPAC.dylib:/cache/probe")
        // Bundle injection and the rest stay first.
        #expect(
            testing(1)["DYLD_INSERT_LIBRARIES"]
                == "__TESTHOST__/Frameworks/libXCTestBundleInject.dylib:/usr/lib/libRPAC.dylib:/cache/probe"
        )
        #expect(testing(1)["LITMUS_TEST_TRACE"] == "/t/trace")
        #expect((targets[2]["UITargetAppEnvironmentVariables"] as? [String: String])?["DYLD_INSERT_LIBRARIES"] == nil)
        // Patching twice inserts the probe once.
        let (again, _) = try XcodeHarness<BoundedExecutor>.patchTestRunPlist(
            patched,
            injected: [:],
            products: "/P",
            insert: "/cache/probe"
        )
        let twice = try #require(
            ((again as? [String: Any])?["TestConfigurations"] as? [[String: Any]])?.first?["TestTargets"]
                as? [[String: Any]]
        )
        #expect(
            (twice[0]["TestingEnvironmentVariables"] as? [String: String])?["DYLD_INSERT_LIBRARIES"]
                == "/usr/lib/libRPAC.dylib:/cache/probe"
        )
        // Without a probe, nothing is inserted.
        let (plain, _) = try XcodeHarness<BoundedExecutor>.patchTestRunPlist(Self.plist, injected: [:], products: "/P")
        let plainTargets = try #require(
            ((plain as? [String: Any])?["TestConfigurations"] as? [[String: Any]])?.first?["TestTargets"]
                as? [[String: Any]]
        )
        #expect((plainTargets[0]["TestingEnvironmentVariables"] as? [String: String])?["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test func `only iOS Simulator destinations get the probe, built for the OS Testing was built for`() throws {
        #expect(XcodeTestProbe.isIOSSimulator("platform=iOS Simulator,id=ABC"))
        #expect(XcodeTestProbe.isIOSSimulator("name=iPhone 18 Pro, platform=iOS Simulator"))
        #expect(!XcodeTestProbe.isIOSSimulator("platform=iOS,id=ABC"))
        #expect(!XcodeTestProbe.isIOSSimulator("platform=macOS"))
        #expect(!XcodeTestProbe.isIOSSimulator("id=ABC"))
        let interface = FileManager.default.temporaryDirectory.appendingPathComponent(
            "litmus-interface-\(UUID().uuidString).swiftinterface"
        ).path
        defer { try? FileManager.default.removeItem(atPath: interface) }
        try Data(
            "// swift-interface-format-version: 1.0\n// swift-module-flags: -target arm64-apple-ios17.0-simulator -O\n"
                .utf8
        ).write(to: URL(fileURLWithPath: interface))
        #expect(XcodeTestProbe.minimumTarget(interface: interface) == "arm64-apple-ios17.0-simulator")
        #expect(XcodeTestProbe.minimumTarget(interface: interface + ".missing") == nil)
    }

    @Test func `the schema runtime looks the probe up by its versioned symbol`() {
        let runtime = SchemaWriter.runtime(symbol: "__s", switches: [(id: "0123456789abcdef", slot: 0)], token: "")
        #expect(runtime.contains(#""\#(XcodeTestProbe.symbol)".withCString"#))
        #expect(runtime.contains("__s_probeLine(id, probe, &pairs)"))
        #expect(XcodeTestProbe.source.contains(#"@_cdecl("\#(XcodeTestProbe.symbol)")"#))
        #expect(XcodeTestProbe.source.contains(#"@_cdecl("litmus_test_probe_init_v1")"#))
    }

    @Test(.timeLimit(.minutes(5)))
    func `the probe builds for the simulator with the installed Xcode`() async throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") else { return }
        let sdk = try await BoundedExecutor().execute(
            ToolCommand(executable: "/usr/bin/xcrun", arguments: ["--sdk", "iphonesimulator", "--show-sdk-path"]),
            directory: FileManager.default.temporaryDirectory.path,
            environment: [:],
            timeout: 60
        )
        guard sdk.exitStatus == 0 else { return }  // no iOS Simulator SDK on this machine
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "litmus-probe-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let built = await XcodeTestProbe.build(
            destination: "platform=iOS Simulator,name=Any",
            into: directory.path,
            executor: BoundedExecutor(),
            logs: directory.path
        )
        let path = try built.get()
        let symbols = try await BoundedExecutor().execute(
            ToolCommand(executable: "/usr/bin/nm", arguments: ["-gU", path]),
            directory: directory.path,
            environment: [:],
            timeout: 60
        )
        let exported = String(decoding: symbols.stdout, as: UTF8.self)
        #expect(exported.contains("_" + XcodeTestProbe.symbol))
        #expect(exported.contains("_litmus_test_probe_init_v1"))
        let refused = await XcodeTestProbe.build(
            destination: "platform=macOS",
            into: directory.path,
            executor: BoundedExecutor(),
            logs: directory.path
        )
        #expect((try? refused.get()) == nil)
    }
}
