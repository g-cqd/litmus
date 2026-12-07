internal import Foundation

/// Runs `makeCommand(streamPath)`, interposing a FIFO into `events` when `collectPerTestReach` is enabled.
func runEventStream<Executor: ProcessExecutor>(
    executor: Executor,
    request: TestRunRequest,
    stem: String,
    events: String,
    directory: String,
    baseEnvironment: [String: String],
    traceKey: String,
    deadline: Int,
    makeCommand: (String) -> ToolCommand
) async throws -> (output: ProcessOutput?, stoppedOnFailure: Bool) {
    guard request.collectPerTestReach else {
        return try await runWatching(
            executor,
            makeCommand(events),
            directory: directory,
            environment: baseEnvironment,
            deadline: deadline,
            events: events,
            failFast: request.failFast,
            supervision: request.supervision
        )
    }
    let fifo = "\(request.temporaryDirectory)/\(stem).fifo"
    var traceEnv = baseEnvironment
    traceEnv[traceKey] = fifo
    let command = makeCommand(fifo)
    return try await withEventFIFO(fifoPath: fifo, outputFile: events) {
        try await runWatching(
            executor,
            command,
            directory: directory,
            environment: traceEnv,
            deadline: deadline,
            events: events,
            failFast: request.failFast,
            supervision: request.supervision
        )
    }
}

/// Runs `body` with a named FIFO at `fifoPath` whose bytes are drained into `outputFile` on a detached thread, so
/// multiple `O_WRONLY | O_APPEND` writers in the child process (`swiftpm-testing-helper` / `SimulatorHelper` and the
/// schema runtime's `LITMUS_TEST_TRACE`) interleave complete lines in causal order without overwriting index 0.
func withEventFIFO<T: Sendable>(
    fifoPath: String,
    outputFile: String,
    body: () async throws -> T
) async throws -> T {
    try? FileManager.default.removeItem(atPath: fifoPath)
    let created = fifoPath.withCString { cPath in unsafe mkfifo(cPath, 0o600) }
    guard created == 0 else {
        throw LitmusFailure("mkfifo failed at \(fifoPath) (errno \(errno))")
    }
    defer { try? FileManager.default.removeItem(atPath: fifoPath) }
    // Opening a FIFO blocks until its other end is open. The drainer used to open the read end so, and a child that never
    // opened the write end (it failed to start, or exited before its first event) left that open blocked, and litmus with
    // it: the unmutated run of a shard on the runner sat in open(2) until the bench ended it (2026-12-07). The read end
    // is opened without waiting, and a write end of litmus's own is held while `body` runs, so the reader neither waits
    // to open nor sees the stream end before the child writes; once `body` is done, closing it ends the stream when the
    // child's writers have closed too.
    let reading = fifoPath.withCString { cPath in unsafe open(cPath, O_RDONLY | O_NONBLOCK | O_CLOEXEC) }
    guard reading >= 0 else { throw LitmusFailure("the event FIFO at \(fifoPath) cannot be opened (errno \(errno))") }
    let holding = fifoPath.withCString { cPath in unsafe open(cPath, O_WRONLY | O_CLOEXEC) }
    guard holding >= 0 else {
        close(reading)
        throw LitmusFailure("the event FIFO at \(fifoPath) cannot be held open (errno \(errno))")
    }
    _ = fcntl(reading, F_SETFL, fcntl(reading, F_GETFL) & ~O_NONBLOCK)
    FileManager.default.createFile(atPath: outputFile, contents: nil)
    // The drainer reads on a thread of its own, started here: a task needs a thread of the cooperative pool to start (one
    // per core), and when other work blocked them all, the drainer had not started when the child wrote, nor when the run
    // ended (three FIFO tests at once on CI's three-core runner, each 74 s, 2026-12-07).
    let (drained, finished) = AsyncStream<Never>.makeStream()
    let drainer = Thread {
        let reader = FileHandle(fileDescriptor: reading, closeOnDealloc: true)
        if let writer = FileHandle(forWritingAtPath: outputFile) {
            while let chunk = try? reader.read(upToCount: 65_536), !chunk.isEmpty {
                try? writer.write(contentsOf: chunk)
            }
            try? writer.close()
        }
        finished.finish()
    }
    drainer.name = "litmus event FIFO"
    drainer.start()
    let result: Result<T, any Error>
    do {
        result = .success(try await body())
    } catch {
        result = .failure(error)
    }
    close(holding)
    for await _ in drained {}
    return try result.get()
}

/// Runs a process while watching a Swift Testing event stream; on the first failing issue the run's monitor stops it
/// (analyzerkit's `BoundedProcess`: TERM then KILL to its group, its session cleaned up after).
func runWatching(
    _ executor: some ProcessExecutor,
    _ command: ToolCommand,
    directory: String,
    environment: [String: String],
    deadline: Int,
    events: String?,
    failFast: Bool,
    supervision base: Supervision = Supervision()
) async throws -> (output: ProcessOutput?, stoppedOnFailure: Bool) {
    var supervision = base
    if failFast, let events {
        supervision.monitor = StreamWatch.monitor(
            path: events,
            interval: .milliseconds(15),
            chunk: 1 << 20,
            bound: 4 << 20
        ) {
            pending in
            (try? TestEvidence.swiftTestingEvents(pending)).map {
                StreamWatch.Look(failed: $0.failed, consumed: $0.consumed)
            }
        }
    }
    let output = try await executor.execute(
        command,
        directory: directory,
        environment: environment,
        timeout: deadline,
        supervision: supervision
    )
    return (output, output.stopReason == failFastReason)
}
