import Foundation
import ProjectModel
import Testing

@testable import LitmusCore

/// `--unsafe-package-tests`: a mutant in a package runs only that package's own test targets.
@Suite struct PackageTestNarrowingTests {
    /// `Fixtures/PackageApp`: an iOS app linking the local package `Kit`; the app's hosted `PackageAppTests` and
    /// the package's `KitTests` both reach `Kit.swift`.
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/PackageApp").resolvingSymlinksInPath().path

    @Test func `package code keeps only its own package's test targets; app code keeps them all`() throws {
        let root = Self.fixture
        let layout = try #require(ProjectLayout.discover(paths: [root]))
        let classification = ProjectClassification.load(layout)
        let kit = root + "/Kit/Sources/Kit/Kit.swift"
        let full = classification.coveringTestTargets(kit, packageOnly: false)
        #expect(Set(full.targets.map(\.name)) == ["KitTests", "PackageAppTests"])
        #expect(!full.narrowed)
        let own = classification.coveringTestTargets(kit, packageOnly: true)
        #expect(own.targets.map(\.name) == ["KitTests"])
        #expect(own.narrowed)
        let app = classification.coveringTestTargets(root + "/App/PackageApp.swift", packageOnly: true)
        #expect(app.targets.map(\.name) == ["PackageAppTests"])
        #expect(!app.narrowed)

        let mutation = { (path: String) in
            Mutation(
                id: path,
                path: path,
                line: 1,
                column: 1,
                operatorID: .replaceRelational,
                start: 0,
                end: 1,
                original: "1",
                replacement: "0",
                sourceFingerprint: ""
            )
        }
        let covering = MutationRunner<BoundedExecutor>.coveringModules(
            [mutation("Kit/Sources/Kit/Kit.swift")],
            root: root,
            modules: ["KitTests", "PackageAppTests"],
            packageOnly: true
        )
        #expect(covering["Kit/Sources/Kit/Kit.swift"] == ["KitTests"])
    }

    @Test func `the option is in the reuse key only when on`() throws {
        let driver = try BuildDriver(root: FileManager.default.temporaryDirectory.path, scheme: nil, destination: nil)
        func inputs(_ on: Bool?) -> ReuseContextInputs {
            ReuseContextInputs(
                toolVersion: "v",
                executionPolicy: "p",
                toolchain: "t",
                driver: driver,
                harness: "h",
                failFast: true,
                killConfirmation: "k",
                memoryLimitMiB: 1,
                timeoutCap: 1,
                timeoutFactor: 1,
                minimumTimeout: 1,
                baselineRepetitions: 1,
                suiteWidth: nil,
                selectTestTargets: true,
                packageTestsOnly: on,
                background: false,
                excluded: []
            )
        }
        let off = String(decoding: try ArtifactCodec.json(inputs(nil)), as: UTF8.self)
        #expect(!off.contains("packageTestsOnly"))
        #expect(!off.contains("testTargets"))
        #expect(try ArtifactCodec.json(inputs(true)) != ArtifactCodec.json(inputs(nil)))
    }
}
