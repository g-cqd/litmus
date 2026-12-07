internal import AemiJSON
internal import AemiJSONCore
internal import Foundation

extension TestEvidence {
    /// Reads a Swift Testing event stream at `path` a piece at a time: however long the file, what is kept is the scan's sets.
    ///
    /// The probes write a reach line each time a mutant site runs, so a hot site writes millions of them: Ask's AskTUITests wrote
    /// 5.9 million, 211 MB, and the whole-file read, capped at 64 MB, called the stream unreadable and the unmutated run
    /// unusable (2026-12-07).
    /// - Throws: when the file cannot be opened or read, or a complete line is not JSON.
    public static func swiftTestingEvents(path: String, piece: Int = 4 << 20) throws -> EventScan {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw LitmusFailure("the Swift Testing event stream at \(path) cannot be opened")
        }
        defer { try? handle.close() }
        var scanner = EventScanner()
        var pending: [UInt8] = []
        while let data = try handle.read(upToCount: piece), !data.isEmpty {
            pending.append(contentsOf: data)
            var start = 0
            while let newline = pending[start...].firstIndex(of: UInt8(ascii: "\n")) {
                try scanner.consume(pending[start..<newline])
                start = newline + 1
            }
            pending.removeFirst(start)
        }
        return scanner.scan
    }

    /// What a Swift Testing event stream says, one complete line at a time.
    struct EventScanner {
        private var failedTests: Set<String> = []
        private var endedTests: Set<String> = []
        private var skippedTests: Set<String> = []
        private var functions: Set<String> = []
        private var perTestReach: [String: Set<String>] = [:]
        private var outsideTests: Set<String> = []
        private var activeFunctions: [String] = []
        /// The short name of the test running last, and the reach ids counted under it already (or outside any test): a hot
        /// site's millionth line changes nothing, and is passed over without a string or a name made for it.
        private var activeName: String?
        private var counted: Set<UInt64> = []
        private var startInstants: [String: Double] = [:]
        private var testDurations: [String: Int64] = [:]
        private var failed = false
        private var ended = false
        private var consumed = 0

        /// The opening of a reach line, `{"litmusReach":"`, read without a JSON parse: they are most of a long stream.
        private static let reachOpening = Array(#"{"litmusReach":""#.utf8)
        private static let reachClosing = Array(#""}"#.utf8)

        private func isFunction(_ id: String) -> Bool { functions.isEmpty ? id.contains("(") : functions.contains(id) }

        /// Reads one complete line, without its newline.
        mutating func consume(_ line: ArraySlice<UInt8>) throws {
            consumed += line.count + 1
            guard !line.isEmpty else { return }
            if let key = Self.reachKey(line) {
                if counted.insert(key).inserted { reached(Self.hexadecimal(key)) }
                return
            }
            let root = try AemiJSON.parse(Array(line)).root
            if let reachID = root.litmusReach.string, reachID.count == 16, reachID.allSatisfy(\.isHexDigit) {
                reached(reachID)
            } else if root.kind.string == "event" {
                event(root.payload)
            } else if root.kind.string == "test", root.payload.kind.string == "function",
                let id = root.payload.id.string
            {
                functions.insert(id)
            }
        }

        /// The mutant a line of exactly `{"litmusReach":"<16 lowercase hex digits>"}` names, as a number; nil for any other
        /// line, which the JSON parse reads.
        private static func reachKey(_ line: ArraySlice<UInt8>) -> UInt64? {
            guard line.count == reachOpening.count + 16 + reachClosing.count, line.starts(with: reachOpening),
                line.suffix(reachClosing.count).elementsEqual(reachClosing)
            else { return nil }
            var key: UInt64 = 0
            for byte in line.dropFirst(reachOpening.count).prefix(16) {
                switch byte {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): key = key << 4 | UInt64(byte - UInt8(ascii: "0"))
                case UInt8(ascii: "a")...UInt8(ascii: "f"): key = key << 4 | UInt64(byte - UInt8(ascii: "a") + 10)
                default: return nil
                }
            }
            return key
        }

        /// `key` as the 16 lowercase hexadecimal digits a reach line names it by.
        private static func hexadecimal(_ key: UInt64) -> String {
            let digits = String(key, radix: 16)
            return String(repeating: "0", count: 16 - digits.count) + digits
        }

        /// The tests running changed: the last one's name is kept, and what was counted under the one before is not.
        private mutating func activeChanged(from previous: String?) {
            guard activeFunctions.last != previous else { return }
            activeName = activeFunctions.last.map(testName)
            counted.removeAll(keepingCapacity: true)
        }

        private mutating func reached(_ reachID: String) {
            if let activeName {
                perTestReach[reachID, default: []].insert(activeName)
            } else {
                outsideTests.insert(reachID)
            }
        }

        private mutating func event(_ payload: JSON) {
            switch payload.kind.string {
            case "issueRecorded":
                let issue = payload.issue
                if issue.isKnown.bool != true, issue.severity.string != "warning" {
                    failed = true
                    if let test = payload.testID.string { failedTests.insert(test) }
                }
            case "runEnded": ended = true
            case "testStarted":
                if let test = payload.testID.string, isFunction(test) {
                    let previous = activeFunctions.last
                    activeFunctions.append(test)
                    activeChanged(from: previous)
                    if let instant = payload.instant.absolute.double { startInstants[test] = instant }
                }
            case "testEnded":
                if let test = payload.testID.string {
                    endedTests.insert(test)
                    let previous = activeFunctions.last
                    activeFunctions.removeAll { $0 == test }
                    activeChanged(from: previous)
                    if let endInstant = payload.instant.absolute.double, let begun = startInstants[test] {
                        let nanos = Int64(max(0, endInstant - begun) * 1_000_000_000)
                        let short = testName(test)
                        testDurations[short] = max(testDurations[short] ?? 0, nanos)
                    }
                }
            case "testSkipped":
                if let test = payload.testID.string {
                    skippedTests.insert(test)
                    let previous = activeFunctions.last
                    activeFunctions.removeAll { $0 == test }
                    activeChanged(from: previous)
                }
            default: break
            }
        }

        /// What the lines read so far say.
        var scan: EventScan {
            var perTestCounts: [String: TestCounts] = [:]
            for id in endedTests where isFunction(id) {
                let short = testName(id)
                let prev = perTestCounts[short] ?? TestCounts(passed: 0, failed: 0, skipped: 0)
                if failedTests.contains(id) {
                    perTestCounts[short] = TestCounts(
                        passed: prev.passed,
                        failed: prev.failed + 1,
                        skipped: prev.skipped
                    )
                } else {
                    perTestCounts[short] = TestCounts(
                        passed: prev.passed + 1,
                        failed: prev.failed,
                        skipped: prev.skipped
                    )
                }
            }
            for id in skippedTests where isFunction(id) {
                let short = testName(id)
                let prev = perTestCounts[short] ?? TestCounts(passed: 0, failed: 0, skipped: 0)
                perTestCounts[short] = TestCounts(passed: prev.passed, failed: prev.failed, skipped: prev.skipped + 1)
            }
            var scan = EventScan(failedTests: failedTests, failed: failed, ended: ended, consumed: consumed)
            scan.endedTests = endedTests
            scan.skippedTests = skippedTests
            scan.functions = functions
            scan.perTestReach = perTestReach
            scan.outsideTests = outsideTests
            scan.testDurations = testDurations
            scan.perTestCounts = perTestCounts
            return scan
        }
    }
}
