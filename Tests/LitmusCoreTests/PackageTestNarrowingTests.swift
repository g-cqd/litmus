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

    @Test func `without the unsafe option, a coverage the project cannot complete narrows nothing`() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "litmus-incomplete-\(UUID().uuidString)"
        )
        .resolvingSymlinksInPath().path
        defer { try? FileManager.default.removeItem(atPath: root) }
        let files = [
            "Kit/Package.swift": """
            // swift-tools-version: 6.0
            import PackageDescription
            let package = Package(name: "Kit", targets: [.target(name: "Kit"), .testTarget(name: "KitTests", dependencies: ["Kit"])])
            """,
            "Kit/Sources/Kit/Kit.swift": "public func kit() -> Int { 1 }\n",
            "Kit/Tests/KitTests/KitTests.swift": "import Kit\n",
            // Its targets are computed: it may hold tests that use Kit.
            "Tool/Package.swift": """
            // swift-tools-version: 6.0
            import PackageDescription
            let names = ["A"]
            let package = Package(name: "Tool", dependencies: [.package(path: "../Kit")], targets: names.map { .target(name: $0) })
            """,
            "Tool/Sources/A/A.swift": "let a = 1\n",
        ]
        for (path, content) in files {
            let url = URL(fileURLWithPath: root + "/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(content.utf8).write(to: url)
        }
        let layout = try #require(ProjectLayout.discover(paths: [root]))
        let classification = ProjectClassification.load(layout)
        let kit = root + "/Kit/Sources/Kit/Kit.swift"
        #expect(classification.coveringTestTargets(kit, packageOnly: false).targets.isEmpty)
        #expect(classification.coveringTestTargets(kit, packageOnly: true).targets.map(\.name) == ["KitTests"])
        #expect(classification.incompleteCoverage([kit]).contains { $0.contains("Tool/Package.swift") })
        let covering = MutationRunner<BoundedExecutor>.coveringModules(
            [
                Mutation(
                    id: "k",
                    path: "Kit/Sources/Kit/Kit.swift",
                    line: 1,
                    column: 1,
                    operatorID: .replaceRelational,
                    start: 0,
                    end: 1,
                    original: "1",
                    replacement: "0",
                    sourceFingerprint: ""
                )
            ],
            root: root,
            modules: ["KitTests"]
        )
        // Left out of the selection: the mutant runs every module.
        #expect(covering["k"] == nil)
    }
}
