internal import Foundation
internal import ProjectModel
internal import SourceCorpus

/// `--all-test-targets`: a shared scheme testing every unit-test target of the Xcode project or workspace, written
/// into the run's own workspace (never the subject's tree), for workspaces whose schemes leave test targets out.
/// Built on analyzerkit's `XcodeNativeTargets` and `XcodeSchemeWriter`.
public enum SynthesizedScheme {
    /// The scheme's name, which the run's driver names.
    public static let name = "__LitmusAllUnitTests"

    /// Writes the scheme into `container` (relative to `workspace`), testing the unit-test targets of the project, or
    /// of every project the workspace lists (`XcodeWorkspace`) inside the run's workspace copy, and the test targets of
    /// the local packages those projects reference; UI-test targets too when `includeUITests`. Listed projects and
    /// packages outside the copy are left out: Litmus never mutates them. A package's tests were left out before, and
    /// every mutant only they cover was reported without coverage (bench all-targets, 2026-12-07: 74 of 145).
    /// - Returns: the scheme's path, the targets it tests by name, the listed projects and packages left out, and the
    ///   packages whose manifests cannot be read without running them.
    /// - Throws: `LitmusFailure` when the workspace cannot be read or no unit-test target is found.
    public static func install(
        workspace: String,
        container: String,
        includeUITests: Bool = false
    ) throws -> (path: String, targets: [String], outside: [String], unreadable: [String]) {
        let containerPath = workspace + "/" + container
        let containerDirectory = (containerPath as NSString).deletingLastPathComponent
        var projects: [String]
        var outside: [String] = []
        if container.hasSuffix(".xcodeproj") {
            projects = [SourcePath.canonical(containerPath)]
        } else {
            guard let listed = XcodeWorkspace.projects(workspace: SourcePath.canonical(containerPath)) else {
                throw LitmusFailure("--all-test-targets: cannot read \(container)/contents.xcworkspacedata")
            }
            let copy = SourcePath.canonical(workspace) + "/"
            projects = listed.filter { $0.hasPrefix(copy) }
            outside = listed.filter { !$0.hasPrefix(copy) }
        }
        let targets = projects.flatMap { project in
            (XcodeNativeTargets.read(project: SourcePath.canonical(project)) ?? []).filter {
                $0.isUnitTest || includeUITests && $0.isUITest
            }
        }
        let copy = SourcePath.canonical(workspace) + "/"
        var packageTests: [XcodePackageTestTarget] = []
        var unreadable: [String] = []
        for project in projects {
            let read = XcodePackageTests.read(project: SourcePath.canonical(project))
            packageTests += read.targets.filter { $0.package.hasPrefix(copy) }
            outside += Set(read.targets.map(\.package).filter { !$0.hasPrefix(copy) }).sorted()
            unreadable += read.unreadable
        }
        guard !targets.isEmpty || !packageTests.isEmpty else {
            throw LitmusFailure("--all-test-targets: no unit-test target in \(container)")
        }
        let directory = containerPath + "/xcshareddata/xcschemes"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/" + name + ".xcscheme"
        let xml = XcodeSchemeWriter.testScheme(
            targets,
            packageTests: packageTests,
            containerDirectory: SourcePath.canonical(containerDirectory)
        )
        try Data(xml.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return (path, targets.map(\.name) + packageTests.map(\.name), outside, unreadable)
    }
}
