import Foundation
import Synchronization
import Testing

@testable import LitmusCore

/// A suite that fails the unmodified run once and passes it the second time is left out, under `xcodebuild` too.
@Suite struct FlakyBaselineTests {
    @Test func `the summary's failed suites are named as -skip-testing takes them`() {
        let summary = """
            {"result":"Failed","totalTestCount":9,"passedTests":7,"failedTests":2,"skippedTests":0,"testFailures":[
              {"failureText":"a","targetName":"AppTests","testIdentifierURL":
               "test://com.apple.xcode/My%20App/AppTests/NetworkTests/%60losing%20reachability%60()"},
              {"failureText":"b","targetName":"AppTests","testIdentifierURL":
               "test://com.apple.xcode/My%20App/AppTests/NetworkTests/other()?args=1"},
              {"failureText":"c","targetName":"LibTests","testIdentifierURL":
               "test://com.apple.xcode/My%20App/LibTests/ParserTests/testEmpty"},
              {"failureText":"d","targetName":"LibTests"}]}
            """
        #expect(
            TestEvidence.xcresultFailedSuites(Array(summary.utf8)) == ["AppTests/NetworkTests", "LibTests/ParserTests"]
        )
        #expect(TestEvidence.xcresultFailedSuites(Array("{}".utf8)).isEmpty)
        #expect(XcodeResultStream.suite(identifierURL: "file:///x") == nil)
    }

    @Test func `xcodebuild is asked to skip the flaky suites`() async throws {
        let harness = ReachTests.ScriptedHarness(kind: "xcodebuild", controlsSwiftTesting: false) { _ in
            ReachTests.result(.passed, passed: 3)
        }
        var judge = try ReachTests().judge(harness)
        judge.skip = ["AppTests/NetworkTests"]
        _ = try await judge.execute(name: "baseline", activeID: "", deadline: 5)
        #expect(harness.requests.withLock { $0.map(\.skipSwiftTesting) } == [["AppTests/NetworkTests"]])
    }

    @Test func `verbose times use a point and one decimal whatever the locale`() {
        #expect(Trace.tenths(0) == "0.0")
        #expect(Trace.tenths(12.34) == "12.3")
        #expect(Trace.tenths(59.96) == "60.0")
    }
}
