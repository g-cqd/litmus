import Foundation
import Testing

@testable import LitmusCore

#if os(macOS)
    /// The schema runtime under the concurrency Swift Testing gives a suite: many threads reaching mutated code at once
    /// while reach is recorded, through the runtime's locks.
    @Suite struct SchemaRuntimeConcurrencyTests {
        @Test(.timeLimit(.minutes(5)))
        func `many threads reaching mutated code while reach is recorded do not trap`() async throws {
            let source = """
                func classify(_ x: Int) -> String {
                    if x > 0 { return "positive" }
                    return x == 0 ? "zero" : "negative"
                }

                """
            let sites = try MutationPlanner.mutations(in: source, path: "Classify.swift", operators: [.negateCondition])
            let rendered = try SchemaWriter.schema(source, mutations: sites, token: "abcd1234")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                "litmus-race-\(UUID().uuidString)"
            )
            .path
            defer { try? FileManager.default.removeItem(atPath: directory) }
            try FileManager.default.createDirectory(atPath: directory + "/reach", withIntermediateDirectories: true)
            try Data(rendered.text.utf8).write(to: URL(fileURLWithPath: directory + "/Classify.swift"))
            let main = """
                import Dispatch
                DispatchQueue.concurrentPerform(iterations: 200_000) { index in
                    _ = classify(index % 3 - 1)
                }
                print("done")

                """
            try Data(main.utf8).write(to: URL(fileURLWithPath: directory + "/main.swift"))
            // Debug, with the exclusivity check a test build has.
            let compiler = try await runTool(
                "/usr/bin/xcrun",
                [
                    "swiftc", "-Onone", "-enforce-exclusivity=checked", "-swift-version", "6", "Classify.swift",
                    "main.swift", "-o", "race",
                ],
                directory: directory
            )
            #expect(compiler.status == 0, "\(compiler.output)")
            for _ in 0..<5 {
                let run = try await runTool(
                    directory + "/race",
                    [],
                    environment: [
                        ActivationEnvironment.key(ActivationEnvironment.coverageDirectory, token: "abcd1234"): directory
                            + "/reach"
                    ],
                    timeout: 120
                )
                #expect(run.status == 0 && run.output.contains("done"), "\(run.output.suffix(400))")
            }
        }
    }
#endif
