internal import Foundation

extension RunSession {
    /// The subject's build in the workspace. Xcode's build service can outlive a cancelled run and hold the
    /// DerivedData build database for a while: a build that fails only on that lock is retried after a wait, at most
    /// three times, before its failure counts.
    func executeBuild() async throws -> ProcessOutput {
        var waited = 0
        while true {
            traceNotes()
            options.trace("build: started (deadline \(options.buildTimeout) s)")
            let begun = clock.now
            let output = try await executor.execute(
                driver.buildCommand(workspace: snapshot.root, artifacts: artifacts),
                directory: driver.executionDirectory(workspace: snapshot.root),
                environment: subjectEnvironment(nil),
                timeout: options.buildTimeout,
                supervision: buildSupervision
            )
            options.trace(
                "build: exit \(output.exitStatus)\(output.timedOut ? ", timed out" : "") after "
                    + Trace.tenths(seconds(clock.now - begun)) + " s"
            )
            guard output.exitStatus != 0, !output.timedOut, Self.buildDatabaseLocked(output), waited < 3 else {
                return output
            }
            waited += 1
            artifact.notes.append(
                "the build database was locked by another build (a build service a cancelled run left running); "
                    + "retried after 20 s (\(waited) of 3)"
            )
            try await Task.sleep(for: .seconds(20))
        }
    }

    static func buildDatabaseLocked(_ output: ProcessOutput) -> Bool {
        let text = String(decoding: output.stdout.suffix(65_536) + output.stderr.suffix(65_536), as: UTF8.self)
        return text.contains("build database") && text.contains("database is locked")
    }
}
