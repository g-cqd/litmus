import Foundation
import Testing

@testable import LitmusCore

/// The event FIFO is drained without litmus ever waiting to open it. Its reader opened it blocking: a child that never opened the
/// write end (it failed to start, or exited before its first event) left litmus in open(2) for good, and the unmutated run
/// of a shard on the runner sat there until the bench ended it (2026-12-07).
@Suite("The event FIFO never waits for a writer that does not come")
struct EventFIFOTests {
    private static func paths() -> (fifo: String, output: String) {
        let base = FileManager.default.temporaryDirectory.appending(path: "fifo-\(UUID().uuidString)").path
        return (base + ".fifo", base + ".jsonl")
    }

    @Test(.timeLimit(.minutes(1)))
    func `a run whose child never opens the FIFO ends, with an empty stream`() async throws {
        let (fifo, output) = Self.paths()
        defer { try? FileManager.default.removeItem(atPath: output) }
        let value = try await withEventFIFO(fifoPath: fifo, outputFile: output) { 7 }
        #expect(value == 7)
        #expect(try Data(contentsOf: URL(filePath: output)).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fifo))
    }

    @Test(.timeLimit(.minutes(1)))
    func `a run that throws before its child starts ends, and the error comes back`() async throws {
        let (fifo, output) = Self.paths()
        defer { try? FileManager.default.removeItem(atPath: output) }
        let error = await #expect(throws: LitmusFailure.self) {
            try await withEventFIFO(fifoPath: fifo, outputFile: output) { () async throws -> Int in
                throw LitmusFailure("no child")
            }
        }
        #expect(error?.description == "no child")
    }

    @Test(.timeLimit(.minutes(1)))
    func `what writers write is drained in full, written before and after the reader is ready`() async throws {
        let (fifo, output) = Self.paths()
        defer { try? FileManager.default.removeItem(atPath: output) }
        try await withEventFIFO(fifoPath: fifo, outputFile: output) {
            // Two writers, one after the other, each opening as a child does.
            for line in ["{\"a\":1}\n", "{\"b\":2}\n"] {
                let writer = try #require(FileHandle(forWritingAtPath: fifo))
                try writer.write(contentsOf: Data(line.utf8))
                try writer.close()
            }
        }
        #expect(try String(contentsOfFile: output, encoding: .utf8) == "{\"a\":1}\n{\"b\":2}\n")
    }
}
