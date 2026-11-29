internal import Foundation

/// A pool kept across runs (`--reuse-simulators`): the same devices, booted once and left booted, for every run on this
/// machine with the same device type and runtime. A device made for a run starts its tests slower until it settles, and
/// sometimes does not take them at all; a reused one is settled. The apps an earlier run installed are removed first, so
/// no run sees another's data.
extension SimulatorPool {
    static var reusablePrefix: String { "reuse-" }

    /// The reusable pool for `template`'s device type and runtime with at least `count` devices, made or extended as
    /// needed; nil when another run holds it (the caller then makes a pool for this run alone).
    static func reusable(
        executor: Executor,
        template: SimulatorDevice,
        count: Int,
        directory: String,
        registry: String = defaultRegistry,
        bootTimeout: Int = 300
    ) async throws -> SimulatorPool? {
        guard count >= 1, let deviceType = template.deviceType else { return nil }
        try FileManager.default.createDirectory(atPath: registry, withIntermediateDirectories: true)
        // @fc:accept cut-then-decode -- a hex digest: ASCII, so every cut is between characters
        let key = String(Digest.sha256(Array((deviceType + "\u{0}" + template.runtime).utf8)).prefix(12))
        let entry = registry + "/" + reusablePrefix + key
        try FileManager.default.createDirectory(atPath: entry, withIntermediateDirectories: true)
        guard let lock = try? WorkspaceLock(path: entry + "/owner.lock") else { return nil }
        do {
            let names = (1...count).map { "litmus-reuse-\(key.prefix(8))-worker-\($0)" }
            let listed = await deviceEntries(executor, directory: directory) ?? []
            var udids: [String] = []
            for name in names {
                if let existing = listed.first(where: { $0["name"] as? String == name }),
                    let udid = existing["udid"] as? String, existing["isAvailable"] as? Bool ?? true
                {
                    udids.append(udid)
                    continue
                }
                udids.append(
                    try await make(
                        executor,
                        ["create", name, deviceType, template.runtime],
                        name: name,
                        directory: directory
                    )
                )
            }
            let ownership = Ownership(runID: reusablePrefix + key, names: names, udids: udids, reusable: true)
            try write(ownership, in: entry)
            try await bootTogether(executor, udids, directory: directory, timeout: bootTimeout) { udid in
                await removeUserApps(executor, udid: udid, directory: directory)
            }
            return SimulatorPool(
                devices: poolDevices(udids, names: names, directory: directory),
                executor: executor,
                directory: directory,
                registry: registry,
                ownership: ownership,
                lock: lock
            )
        } catch {
            lock.release()
            throw error
        }
    }

    /// Uninstalls every app a user installed on `udid` (on a Litmus device, only test hosts of earlier runs).
    static func removeUserApps(_ executor: Executor, udid: String, directory: String) async {
        guard let listing = try? await simctl(executor, ["listapps", udid], directory: directory, timeout: 60),
            listing.exitStatus == 0
        else { return }
        for bundle in userApps(inListing: Data(listing.stdout)) {
            _ = try? await simctl(executor, ["uninstall", udid, bundle], directory: directory, timeout: 60)
        }
    }

    /// The bundle identifiers of the user apps in a `simctl listapps` listing (an OpenStep property list).
    static func userApps(inListing data: Data) -> [String] {
        guard let apps = try? unsafe PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return []
        }
        return apps.compactMap { bundle, info in
            (info as? [String: Any])?["ApplicationType"] as? String == "User" ? bundle : nil
        }.sorted()
    }
}
