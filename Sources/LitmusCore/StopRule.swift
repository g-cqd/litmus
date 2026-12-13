internal import Contracts
internal import Foundation
internal import Synchronization

/// When no more work may start: the time budget (`--budget`) is spent, or the disk holding the run's evidence or its
/// workspace has less free space than `--min-free-disk-mib`. Checked before each schema build and each mutant run.
/// Work in flight finishes; what has not started is recorded as not run with the reason, and the verdicts decided so far
/// stand. A full disk otherwise fails the next write, and the run stops as an error with partial evidence.
final class StopRule: Sendable {
    /// Why work stopped.
    struct Stop: Sendable, Equatable {
        /// `time` or `disk`: `RunArtifact.budget.stoppedBy`.
        let kind: String
        /// What ran out, completing "… before it was decided".
        let reason: String
    }

    private let end: ContinuousClock.Instant?
    private let budgetSeconds: Int
    private let floorBytes: Int64
    private let paths: [String]
    private let free: @Sendable (String) -> Int64?
    private let stopped = Mutex<Stop?>(nil)

    /// - Parameters:
    ///   - floorBytes: the free space below which no more work starts; 0 or less checks nothing.
    ///   - paths: the directories whose volumes are checked.
    ///   - free: the bytes available on the volume of a path; the system's figure for important use by default.
    init(
        end: ContinuousClock.Instant?,
        budgetSeconds: Int?,
        floorBytes: Int64,
        paths: [String],
        free: @escaping @Sendable (String) -> Int64? = StopRule.availableBytes
    ) {
        self.end = end
        self.budgetSeconds = budgetSeconds ?? 0
        self.floorBytes = floorBytes
        self.paths = paths
        self.free = free
    }

    /// The reason to stop, once one holds; nil to go on. A stop holds for the rest of the run.
    func check(startingBy start: ContinuousClock.Instant = .now) -> Stop? {
        if let stop = stopped.withLock({ $0 }) { return stop }
        var found: Stop?
        if let end, start > end {
            found = Stop(kind: "time", reason: "the time budget (\(budgetSeconds) s) ran out")
        } else if floorBytes > 0 {
            for path in paths {
                guard let available = free(path), Self.isBelowDiskFloor(available: available, floorBytes: floorBytes)
                else { continue }
                found = Stop(
                    kind: "disk",
                    reason: "the disk of \(path) had \(Self.mebibytes(available)) MiB free, under the "
                        + "\(Self.mebibytes(floorBytes)) MiB floor (--min-free-disk-mib)"
                )
                break
            }
        }
        guard let found else { return nil }
        return stopped.withLock { current in
            if current == nil { current = found }
            return current
        }
    }

    /// The stop that held, if any: for notes after the work.
    var stop: Stop? { stopped.withLock { $0 } }

    /// Checks whether free disk space `available` violates a positive `floorBytes` threshold.
    @Proof(.realizes, .smt2("isBelowDiskFloor"))
    @Spec(
        requires: ["available >= 0", "floorBytes >= 0"],
        ensures: ["implies(result, floorBytes > 0 && available < floorBytes)"]
    )
    static func isBelowDiskFloor(available: Int64, floorBytes: Int64) -> Bool {
        floorBytes > 0 && available < floorBytes
    }

    /// Converts a non-negative byte count into whole mebibytes without overflow.
    @Proof(.realizes, .smt2("mebibytes"))
    @Spec(
        requires: ["bytes >= 0"],
        ensures: ["result >= 0", "result <= bytes"]
    )
    static func mebibytes(_ bytes: Int64) -> Int64 { bytes / 1_048_576 }

    /// The bytes available on the volume of `path`, for important use (what the system frees for it included); nil when
    /// it cannot be read.
    @Sendable static func availableBytes(_ path: String) -> Int64? {
        var url = URL(fileURLWithPath: path)
        // The nearest existing ancestor: the directory may not exist yet.
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        // The larger of what the volume would free for important use and what is free now: the first counts purgeable
        // space, but a CI runner can report it as 0 with gigabytes free, and the run stopped before any build on the floor
        // (litmus's own tag run under the address sanitizer, 2026-12-07).
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        let important = values?.volumeAvailableCapacityForImportantUsage
        let free = values?.volumeAvailableCapacity.map(Int64.init)
        switch (important, free) {
        case (nil, nil): return nil
        case (let important?, nil): return important
        case (nil, let free?): return free
        case (let important?, let free?): return max(important, free)
        }
    }
}
