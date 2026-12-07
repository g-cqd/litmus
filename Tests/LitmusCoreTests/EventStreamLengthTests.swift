import Foundation
import SourceCorpus
import Testing

@testable import LitmusCore

/// A Swift Testing event stream is read however long it is. The probes write a reach line each time a mutant site runs; Ask's
/// AskTUITests wrote 5.9 million, 211 MB, and the whole-file read, capped at 64 MB, made the unmutated run unusable (2026-12-07).
@Suite("A Swift Testing event stream is read however long it is")
struct EventStreamLengthTests {
    private static let test = "M.T/`a`()"
    private static let hot = "0123456789abcdef"
    private static let warm = "fedcba9876543210"

    /// The stream of one test that reaches `hot` and `warm` alternately `repeats` times each.
    private static func stream(repeats: Int, write: (String) throws -> Void) throws {
        try write(#"{"kind":"test","payload":{"id":"\#(test)","kind":"function"},"version":0}"# + "\n")
        try write(
            #"{"kind":"event","payload":{"instant":{"absolute":1.0},"kind":"testStarted","testID":"\#(test)"},"version":0}"#
                + "\n"
        )
        let pair = #"{"litmusReach":"\#(hot)"}"# + "\n" + #"{"litmusReach":"\#(warm)"}"# + "\n"
        let block = String(repeating: pair, count: min(repeats, 10_000))
        for _ in 0..<repeats / 10_000 { try write(block) }
        if repeats < 10_000 { try write(block) }
        try write(
            #"{"kind":"event","payload":{"instant":{"absolute":2.0},"kind":"testEnded","testID":"\#(test)"},"version":0}"#
                + "\n"
        )
        try write(#"{"litmusReach":"\#(hot)"}"# + "\n")
        try write(#"{"kind":"event","payload":{"kind":"runEnded"},"version":0}"# + "\n")
    }

    private static func file(repeats: Int) throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "events-\(UUID().uuidString).jsonl").path
        FileManager.default.createFile(atPath: path, contents: nil)
        let handle = try #require(FileHandle(forWritingAtPath: path))
        defer { try? handle.close() }
        try stream(repeats: repeats) { try handle.write(contentsOf: Data($0.utf8)) }
        return path
    }

    @Test func `a stream longer than the whole-file read took is read, its reach kept per test`() throws {
        // 2.1 million reach lines, 72 MB.
        let path = try Self.file(repeats: 1_050_000)
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(throws: (any Error).self, "the whole-file read the harnesses used") {
            try TestEvidence.swiftTestingEvents(BoundedFileReader.read(path: path, cap: 64 << 20))
        }
        let scan = try TestEvidence.swiftTestingEvents(path: path)
        #expect(scan.ended)
        #expect(scan.counts.passed == 1)
        #expect(scan.perTestReach == [Self.hot: [testName(Self.test)], Self.warm: [testName(Self.test)]])
        #expect(scan.outsideTests == [Self.hot], "the reach after the test ended")
    }

    @Test(arguments: [1, 7, 64, 4 << 20])
    func `read a piece at a time, a stream says what it says whole`(piece: Int) throws {
        let path = try Self.file(repeats: 3)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let whole = try TestEvidence.swiftTestingEvents(Array(try Data(contentsOf: URL(filePath: path))))
        #expect(try TestEvidence.swiftTestingEvents(path: path, piece: piece) == whole)
    }

    @Test func `a reach line read without a parse names what a parse would, and any other shape is parsed`() throws {
        let lines = [
            #"{"litmusReach":"\#(Self.hot)"}"#,
            #"{ "litmusReach" : "\#(Self.warm)" }"#,
            #"{"litmusReach":"\#(Self.hot)","test":"x"}"#,
            #"{"litmusReach":"0123456789abcdeZ"}"#,
            #"{"litmusReach":"0123456789abcde"}"#,
        ]
        let scan = try TestEvidence.swiftTestingEvents(Array((lines.joined(separator: "\n") + "\n").utf8))
        #expect(scan.outsideTests == [Self.hot, Self.warm])
        #expect(scan.consumed == lines.joined(separator: "\n").utf8.count + 1)
    }

    @Test func `an id counted once under a test is counted again under the next, and outside any`() throws {
        func started(_ id: String) -> String {
            #"{"kind":"event","payload":{"kind":"testStarted","testID":"\#(id)"},"version":0}"#
        }
        func ended(_ id: String) -> String {
            #"{"kind":"event","payload":{"kind":"testEnded","testID":"\#(id)"},"version":0}"#
        }
        let reach = #"{"litmusReach":"\#(Self.hot)"}"#
        let lines = [
            reach, started("M.T/`a`()"), reach, reach, ended("M.T/`a`()"), reach, started("M.T/`b`()"), reach,
            started("M.T/`c`()"), reach, ended("M.T/`c`()"), reach, ended("M.T/`b`()"),
        ]
        let scan = try TestEvidence.swiftTestingEvents(Array((lines.joined(separator: "\n") + "\n").utf8))
        let names = ["M.T/`a`()", "M.T/`b`()", "M.T/`c`()"].map(testName)
        #expect(scan.perTestReach == [Self.hot: Set(names)], "b again after c ended")
        #expect(scan.outsideTests == [Self.hot])
    }

    @Test func `a malformed complete line is rejected, and an unfinished last line is left for later`() throws {
        #expect(throws: (any Error).self) { try TestEvidence.swiftTestingEvents(Array("{nope\n".utf8)) }
        let partial = try TestEvidence.swiftTestingEvents(Array(#"{"litmusReach":"\#(Self.hot)"}"#.utf8))
        #expect(partial.consumed == 0)
        #expect(partial.outsideTests.isEmpty)
    }
}
