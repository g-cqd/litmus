import Foundation
import Testing

@testable import LitmusCore

#if os(macOS)
    /// The schema runtime leaves `errno` as the program left it. A switch is evaluated between a system call and the
    /// program's read of `errno` (`if mkdir(path, 0o700) != 0, errno != EEXIST`); the runtime's own calls on its first
    /// evaluation (the environment, the trace file, the control page) set `errno`, and the program then read theirs: Ask's
    /// credential file failed with "permission denied" on a folder that was there, no mutant active, and litmus took the
    /// file's mutants for infrastructure errors (Ask's mutation run of 2026-12-07).
    @Suite struct SchemaRuntimeErrnoTests {
        static let source = """
            import Darwin

            func madeOrThere(_ path: String) -> Bool {
                if mkdir(path, 0o700) != 0, errno != EEXIST { return false }
                return true
            }

            """

        @Test(.timeLimit(.minutes(5)))
        func `errno read after a switch is the program's own`() async throws {
            let sites = try MutationPlanner.mutations(
                in: Self.source,
                path: "Folder.swift",
                operators: Set(MutationOperator.allCases)
            )
            #expect(!sites.isEmpty)
            let rendered = try SchemaWriter.schema(Self.source, mutations: sites, token: "e44f00d1")
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("litmus-errno-\(UUID().uuidString)").path
            defer { try? FileManager.default.removeItem(atPath: directory) }
            try FileManager.default.createDirectory(atPath: directory + "/there", withIntermediateDirectories: true)
            try Data(rendered.text.utf8).write(to: URL(fileURLWithPath: directory + "/Folder.swift"))
            let main = """
                print(madeOrThere(CommandLine.arguments[1]) ? "there" : "refused")

                """
            try Data(main.utf8).write(to: URL(fileURLWithPath: directory + "/main.swift"))
            let compiler = try await runTool(
                "/usr/bin/xcrun",
                ["swiftc", "-swift-version", "6", "Folder.swift", "main.swift", "-o", "folder"],
                directory: directory
            )
            #expect(compiler.status == 0, "\(compiler.output)")
            // A reach folder the runtime cannot write in: each switch's first evaluation fails a call of the runtime's own,
            // the one after `mkdir` among them, and the failure sets errno.
            let run = try await runTool(
                directory + "/folder",
                [directory + "/there"],
                environment: [
                    ActivationEnvironment.key(ActivationEnvironment.coverageDirectory, token: "e44f00d1"): directory
                        + "/absent"
                ],
                timeout: 120
            )
            #expect(run.status == 0)
            #expect(run.output.trimmingCharacters(in: .whitespacesAndNewlines) == "there", "\(run.output.suffix(400))")
        }
    }
#endif
