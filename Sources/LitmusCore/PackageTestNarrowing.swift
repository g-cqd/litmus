internal import Contracts
internal import ProjectModel

extension ProjectClassification {
    /// The test targets that can reach `path`. With `packageOnly` (`--package-tests-only`), only those of the Swift
    /// package compiling it, like mutest-swift: an app or another package that also reaches the file is left out. A
    /// file no package compiles (app code), or whose package has no covering test target, keeps every covering target.
    /// `narrowed` says whether the package alone was kept.
    ///
    /// Without `packageOnly`, narrowing needs every test target that can run the file's code
    /// (`Narrowing.detecting_run_meets_covering`, proofs/Litmus/Narrowing.lean): when the project does not tell them all
    /// (``TestTargetCoverage/incomplete``), none is returned, and the callers narrow nothing.
    @Proof(.relies, .lean("Litmus.Narrowing.detecting_run_meets_covering"))
    func coveringTestTargets(_ path: String, packageOnly: Bool) -> (targets: [ProjectTarget], narrowed: Bool) {
        let coverage = testTargetCoverage(covering: path)
        guard coverage.isComplete || packageOnly else { return ([], false) }
        let all = coverage.targets
        guard packageOnly, case .targets(let compiling) = classify(path).provenance else { return (all, false) }
        let manifests = Set(compiling.filter { !$0.isTest && !$0.container.hasSuffix(".xcodeproj") }.map(\.container))
        let own = all.filter { manifests.contains($0.container) }
        guard !own.isEmpty else { return (all, false) }
        return (own, own.count < all.count)
    }

    /// Why the covering test targets of some of `paths` (canonical) are not known to be all, without repeats: what
    /// keeps those files' mutants from being narrowed.
    func incompleteCoverage(_ paths: some Sequence<String>) -> [String] {
        var reasons: [String] = []
        for path in paths {
            for reason in testTargetCoverage(covering: path).incomplete where !reasons.contains(reason) {
                reasons.append(reason)
            }
        }
        return reasons
    }
}
