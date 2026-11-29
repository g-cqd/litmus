internal import ProjectModel

extension ProjectClassification {
    /// The test targets that can reach `path`. With `packageOnly` (`--unsafe-package-tests`), only those of the Swift
    /// package compiling it, like mutest-swift: an app or another package that also reaches the file is left out. A
    /// file no package compiles (app code), or whose package has no covering test target, keeps every covering target.
    /// `narrowed` says whether the package alone was kept.
    func coveringTestTargets(_ path: String, packageOnly: Bool) -> (targets: [ProjectTarget], narrowed: Bool) {
        let all = testTargets(covering: path)
        guard packageOnly, case .targets(let compiling) = classify(path).provenance else { return (all, false) }
        let manifests = Set(compiling.filter { !$0.isTest && !$0.container.hasSuffix(".xcodeproj") }.map(\.container))
        let own = all.filter { manifests.contains($0.container) }
        guard !own.isEmpty else { return (all, false) }
        return (own, own.count < all.count)
    }
}
