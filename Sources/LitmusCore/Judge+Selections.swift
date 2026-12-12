internal import AemiRuntime
internal import Contracts
internal import Foundation

extension Judge {
    /// Each distinct run of reaching tests the `covered` mutants will make (``selectionStages(_:)``) must pass with no
    /// mutant active, counting what the baseline counted for those tests; a mutant with a run that does not loses its
    /// per-test reach and runs its covering modules, as without it. Returns how many lost it.
    ///
    /// The hypothesis `hU` of `Narrowing.narrowed_kill_genuine` (proofs/Litmus/Narrowing.lean): a narrowed kill comes from a
    /// run that passes without the mutant. A single pass sees the reaching tests run together with every other test;
    /// alone, a suite can fail on its own (it relied on another's state), and a failure there is not the mutant's.
    /// - Parameter alreadyVerified: test sets (as sorted arrays) that already passed a counted control run without any
    ///   mutant active in this session; skipped here and updated with every newly passing set.
    @Proof(.establishes, .lean("Litmus.Narrowing.narrowed_kill_genuine"))
    mutating func controlSelections(
        _ covered: [Mutation],
        name: String,
        workers: Int,
        alreadyVerified: inout Set<[String]>
    ) async throws -> Int {
        let runs = Set(covered.flatMap { selectionStages($0) ?? [] })
            .sorted { $0.joined(separator: "\u{0}") < $1.joined(separator: "\u{0}") }
        guard !runs.isEmpty else { return 0 }
        let passing = try await passingControls(
            runs,
            name: "\(name)-selection-control",
            workers: workers,
            counted: true,
            reusing: alreadyVerified
        )
        for set in passing { alreadyVerified.insert(set.sorted()) }
        var dropped = 0
        for site in covered {
            guard let stages = selectionStages(site), !stages.allSatisfy(passing.contains) else { continue }
            reach[site.id] = nil
            dropped += 1
        }
        return dropped
    }

    mutating func controlSelections(_ covered: [Mutation], name: String, workers: Int) async throws -> Int {
        var none: Set<[String]> = []
        return try await controlSelections(covered, name: name, workers: workers, alreadyVerified: &none)
    }

    /// The test sets that pass, each run alone with no mutant active, across `workers`: run `<name>-<index>`, and with
    /// `counted`, counting what the baseline counted for those tests. A set not run before `until` does not pass.
    func passingControls(
        _ sets: [[String]],
        name: String,
        workers: Int,
        counted: Bool = false,
        reusing alreadyVerified: Set<[String]> = [],
        until stop: StopRule? = nil
    ) async throws -> Set<[String]> {
        var passing = Set(sets.filter { alreadyVerified.contains($0.sorted()) })
        let pending = sets.filter { !alreadyVerified.contains($0.sorted()) }
        guard !pending.isEmpty else { return passing }
        let controlling = self
        try await forEachConcurrently(
            Array(pending.enumerated()),
            limit: workers,
            { pair -> Bool in
                if stop?.check() != nil { return false }
                let control = try await controlling.execute(
                    name: "\(name)-\(pair.offset)",
                    activeID: "",
                    deadline: controlling.parallelDeadline,
                    only: pair.element
                )
                guard control.result.outcome == .passed else { return false }
                return !counted
                    || control.result.counts == Judge.passing(pair.element.map { controlling.testCounts[$0] })
            }
        ) { index, passed in
            if passed { passing.insert(pending[index]) }
        }
        return passing
    }
}
