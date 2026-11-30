import Foundation
import Testing

@testable import LitmusCore

/// Starts, through the real executor, a shell whose background child leaves the process group (as `swift test`'s
/// testing helper does), and returns the child's pid once the executor has returned.
private func escapedChild(shellTail: String, timeout: Int) async throws -> (pid_t, ProcessOutput) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("litmus-reaper-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let pidFile = directory.appendingPathComponent("pid").path
    let script =
        "/usr/bin/perl -e 'setpgrp(0,0); open(F, \">\", \"\(pidFile)\"); print F $$; close F; sleep 600' & \(shellTail)"
    let output = try await BoundedExecutor().execute(
        ToolCommand(executable: "/bin/sh", arguments: ["-c", script]),
        directory: directory.path,
        environment: [:],
        timeout: timeout
    )
    let pid = pid_t(try String(contentsOfFile: pidFile, encoding: .utf8)) ?? 0
    return (pid, output)
}

/// Whether `pid` is gone; an orphan killed by SIGKILL is reaped by launchd shortly after.
private func gone(_ pid: pid_t) async throws -> Bool {
    for _ in 0..<50 {
        if kill(pid, 0) != 0, errno == ESRCH { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return false
}

@Test(.timeLimit(.minutes(10))) func `a child that left the process group does not outlive a command that exited`()
    async throws
{
    let (pid, output) = try await escapedChild(shellTail: "sleep 1; exit 0", timeout: 30)
    #expect(output.exitStatus == 0)
    #expect(pid > 1)
    #expect(try await gone(pid))
}

@Test(.timeLimit(.minutes(10))) func `a child that left the process group does not outlive a command that timed out`()
    async throws
{
    let (pid, output) = try await escapedChild(shellTail: "sleep 600", timeout: 2)
    #expect(output.timedOut)
    #expect(pid > 1)
    #expect(try await gone(pid))
}

@Test(.timeLimit(.minutes(10))) func `arguments pass through unchanged`() async throws {
    let arguments = ["plain", "with space", "", "quote's \"double\"", "$HOME", "-c", "*"]
    let output = try await BoundedExecutor().execute(
        ToolCommand(executable: "/usr/bin/printf", arguments: ["%s\\n"] + arguments),
        directory: "/",
        environment: [:],
        timeout: 30
    )
    #expect(output.exitStatus == 0)
    #expect(String(decoding: output.stdout, as: UTF8.self) == arguments.map { $0 + "\n" }.joined())
}

@Test(.timeLimit(.minutes(10))) func `a missing executable is an error`() async throws {
    await #expect(throws: LitmusFailure.self) {
        try await BoundedExecutor().execute(
            ToolCommand(executable: "/nonexistent/litmus-tool", arguments: []),
            directory: "/",
            environment: [:],
            timeout: 30
        )
    }
}

/// An executable outside SIP (`/usr/bin/env` is protected, so dyld would strip DYLD_* from it whatever the shell did).
private let unprotectedPython = "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"

@Test(.timeLimit(.minutes(10)), .enabled(if: FileManager.default.isExecutableFile(atPath: unprotectedPython)))
func `DYLD variables reach a command outside SIP`() async throws {
    let output = try await BoundedExecutor().execute(
        ToolCommand(
            executable: unprotectedPython,
            arguments: ["-c", "import os\nfor k, v in sorted(os.environ.items()): print(k + '=' + v)"]
        ),
        directory: "/",
        environment: ["DYLD_FRAMEWORK_PATH": "/a b/frameworks", "DYLD_LIBRARY_PATH": "/lib"],
        timeout: 30
    )
    let lines = String(decoding: output.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
    #expect(lines.contains("DYLD_FRAMEWORK_PATH=/a b/frameworks"))
    #expect(lines.contains("DYLD_LIBRARY_PATH=/lib"))
    #expect(!lines.contains { $0.hasPrefix("LITMUS_TRAMPOLINE_") })
}

@Test(.timeLimit(.minutes(10))) func `a monitor stops the command and its reason is kept`() async throws {
    var supervision = Supervision()
    supervision.monitor = { stop in
        try? await Task.sleep(for: .milliseconds(150))
        stop(failFastReason)
    }
    // The child outlives any scheduling delay: under a loaded sanitizer run, spawning it and starting the monitor took
    // seconds, and a 30 s child once finished before the stop arrived.
    let output = try await BoundedExecutor().execute(
        ToolCommand(executable: "/bin/sleep", arguments: ["300"]),
        directory: "/",
        environment: [:],
        timeout: 400,
        supervision: supervision
    )
    #expect(output.stopReason == failFastReason)
    #expect(output.terminationSignal == SIGTERM)
}

@Test(.timeLimit(.minutes(10))) func `a command past the memory limit is stopped and says so`() async throws {
    var supervision = Supervision()
    supervision.memoryLimitBytes = 64 << 20
    supervision.sampling = .milliseconds(25)
    // The child outlives any scheduling delay: under a loaded sanitizer run, a 30 s child once finished before the
    // sampler or the deadline ran at all.
    let output = try await BoundedExecutor().execute(
        ToolCommand(executable: "/usr/bin/perl", arguments: ["-e", "my $x = 'a' x 400_000_000; sleep 300"]),
        directory: "/",
        environment: [:],
        timeout: 400,
        supervision: supervision
    )
    #expect(output.exceededMemory)
    #expect((output.peakFootprintBytes ?? 0) > 64 << 20)
    #expect(abnormalEnd(output, "XCTest").contains("memory limit"))
}

@Test(.timeLimit(.minutes(10))) func `a crash is told by its signal`() async throws {
    let output = try await BoundedExecutor().execute(
        ToolCommand(executable: "/bin/sh", arguments: ["-c", "kill -ABRT $$"]),
        directory: "/",
        environment: [:],
        timeout: 20
    )
    #expect(output.terminationSignal == SIGABRT)
    #expect(abnormalEnd(output, "XCTest") == "XCTest was terminated by signal \(SIGABRT)")
    let exited = try await BoundedExecutor().execute(
        ToolCommand(executable: "/bin/sh", arguments: ["-c", "exit 134"]),
        directory: "/",
        environment: [:],
        timeout: 20
    )
    #expect(exited.terminationSignal == nil)
}
