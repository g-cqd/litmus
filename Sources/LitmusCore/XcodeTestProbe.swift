internal import AemiText
internal import Contracts
internal import Foundation

/// Proof: the relation `reaches t m` of `Narrowing.Suite` (proofs/Litmus/Narrowing.lean), per test unit, for runs under `xcodebuild`.
///
/// The library Litmus inserts (`DYLD_INSERT_LIBRARIES`) into simulator test processes when a control run collects
/// per-test reach under `xcodebuild`: it names the test running on the calling task or thread, which the schema
/// runtime records next to each mutant it reaches (`{"litmusReach":…,"test":…}`).
///
/// - Swift Testing: `Test.current`, a task-local, so tests running in parallel and `Task {}` work are told apart; a
///   detached task or another thread names no test.
/// - XCTest: the case an `XCTestObservation` observer saw start (XCTest runs one case at a time per process), named by
///   XCTest's own identifier (`-[XCTestCase _xctTestIdentifier]`, its `components`), else by the public class and
///   selector.
///
/// Private API is read, never driven: only getters (`@@:`), each resolved on a class from the image expected, with the
/// method's type encoding checked before its implementation is called, on a receiver of that class. Nothing called can
/// raise (no unknown selector, no key-value coding) or trap on a precondition (no private initializer: one tried while
/// probing crashed the test host). Whatever does not check out names no test, and the mutant keeps running every
/// covering module: the probe can narrow less, never wrongly.
@Proof(.establishes, .lean("Litmus.Narrowing.Suite"), note: "the relation `reaches`, per test unit, under xcodebuild")
enum XcodeTestProbe {
    /// The C symbol the schema runtime looks up (`dlsym`); versioned with the record it returns.
    static let symbol = "litmus_current_test_v1"
    /// Separates a record's fields: the scope (`M<module>` or `B<bundle file name>`), then the identifier components.
    static let separator: Character = "\u{1F}"

    /// Builds the probe for the run's destination, or says why not. Only iOS Simulator destinations: inserting a
    /// library is how simulators run test hosts; devices refuse it, and other platforms are not verified.
    static func build(
        destination: String?,
        into directory: String,
        executor: some ProcessExecutor,
        logs: String
    ) async -> Result<String, LitmusFailure> {
        guard let destination, isIOSSimulator(destination) else {
            return .failure(LitmusFailure("the destination is not an iOS Simulator"))
        }
        do {
            let toolchain = try await SimulatorToolchain.resolve(executor: executor, directory: directory)
            let (sdk, compiler) = (toolchain.sdk, toolchain.compiler)
            let (frameworks, libraries) = (toolchain.frameworks, toolchain.libraries)
            let architecture = HelperCache.architecture
            // The oldest OS Testing itself was built for: the probe then loads wherever Testing does.
            let interface =
                "\(frameworks)/Testing.framework/Modules/Testing.swiftmodule/"
                + "\(architecture)-apple-ios-simulator.swiftinterface"
            let target = minimumTarget(interface: interface) ?? "\(architecture)-apple-ios17.0-simulator"
            let path = try await HelperCache.helper(
                name: "xcode-test-probe",
                label: "Xcode test probe",
                source: source,
                compiler: compiler + "\u{0}" + target + "\u{0}" + sdk,
                directory: directory,
                executor: executor,
                logs: logs
            ) { source, output, _ in
                [
                    "--sdk", "iphonesimulator", "swiftc", "-parse-as-library", "-swift-version", "6", "-O",
                    "-emit-library", "-module-name", "LitmusTestProbe", "-target", target, "-sdk", sdk,
                    "-F", frameworks, "-I", libraries, "-L", libraries,
                    "-framework", "Testing", "-framework", "XCTest",
                    "-Xlinker", "-rpath", "-Xlinker", frameworks, "-Xlinker", "-rpath", "-Xlinker", libraries,
                    "-Xlinker", "-init", "-Xlinker", "_litmus_test_probe_init_v1",
                    source, "-o", output,
                ]
            }
            return .success(path)
        } catch let failure as LitmusFailure {
            return .failure(failure)
        } catch {
            return .failure(LitmusFailure("\(error)"))
        }
    }

    /// Whether `destination` (`-destination`'s value) names an iOS Simulator.
    static func isIOSSimulator(_ destination: String) -> Bool {
        destination.split(separator: ",").contains {
            $0.trimmedHorizontalWhitespace.caseInsensitiveCompare("platform=iOS Simulator") == .orderedSame
        }
    }

    /// The `-target` of a `.swiftinterface`'s `swift-module-flags`; nil when unreadable.
    static func minimumTarget(interface: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: interface) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        guard let flags = head.split(separator: "\n").first(where: { $0.hasPrefix("// swift-module-flags:") }) else {
            return nil
        }
        let words = flags.split(separator: " ")
        guard let index = words.firstIndex(of: "-target"), index + 1 < words.count else { return nil }
        let target = String(words[index + 1])
        return target.hasSuffix("-simulator") ? target : nil
    }

    /// One probe record (`test` of a trace line) as the test unit `-only-testing` takes: `Target/<first component>`,
    /// the outermost suite or a top-level test, with the scope mapped to its test target. Nil when the record is not
    /// understood or its scope is no target of the run.
    static func unit(_ record: String, targets: TestTargetNames) -> String? {
        let fields = record.split(separator: separator, omittingEmptySubsequences: false)
        guard fields.count >= 2, let scope = fields.first, let kind = scope.first, !fields[1].isEmpty else {
            return nil
        }
        let name = String(scope.dropFirst())
        let target: String?
        switch kind {
        case "M": target = targets.byModule[name]
        case "B": target = targets.byBundle[name]
        default: target = nil
        }
        return target.map { $0 + "/" + fields[1] }
    }

    /// The probe's source, compiled with `swiftc` for the simulator (see the type's documentation).
    static let source = #"""
        // litmus: Xcode test probe (litmus_current_test_v1); built and inserted by Litmus, never part of a project
        import Foundation
        import ObjectiveC
        import Testing
        import XCTest

        /// A method's type encoding without frame offsets and qualifiers: the shape a call depends on.
        private func shape(_ encoding: UnsafePointer<CChar>) -> String {
            String(String(cString: encoding).filter { !$0.isNumber && !"rnNoORV".contains($0) })
        }

        /// A class by name, only when the image that defines it is `image`.
        private func runtimeClass(_ name: String, image: String) -> AnyClass? {
            guard let found = objc_getClass(name) as? AnyClass, let defining = class_getImageName(found),
                String(cString: defining).hasSuffix("/" + image)
            else { return nil }
            return found
        }

        /// `-(id)selector` of `object`, when its class defines it with exactly that shape; nil otherwise.
        private func objectGetter(_ object: AnyObject, _ selector: String) -> AnyObject? {
            let name = sel_registerName(selector)
            guard let method = class_getInstanceMethod(object_getClass(object), name),
                let encoding = method_getTypeEncoding(method), shape(encoding) == "@@:"
            else { return nil }
            typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
            return unsafe unsafeBitCast(method_getImplementation(method), to: Getter.self)(object, name)?
                .takeUnretainedValue()
        }

        private let testCaseClass: AnyClass? = runtimeClass("XCTestCase", image: "XCTestCore")
        private let identifierClass: AnyClass? = runtimeClass("XCTTestIdentifier", image: "XCTestCore")

        /// XCTest's own components of `testCase`'s identifier (`["Class", "method"]`), else the public class and selector.
        private func components(of testCase: XCTestCase) -> [String]? {
            if let testCaseClass, let identifierClass, testCase.isKind(of: testCaseClass),
                let identifier = objectGetter(testCase, "_xctTestIdentifier"), identifier.isKind(of: identifierClass),
                let parts = objectGetter(identifier, "components") as? [String], !parts.isEmpty,
                !parts.contains(where: \.isEmpty)
            {
                return parts
            }
            guard let selector = testCase.invocation?.selector else { return nil }
            let type = String(reflecting: Swift.type(of: testCase))
            let className = type.split(separator: ".").last.map(String.init) ?? type
            return [className, NSStringFromSelector(selector)]
        }

        /// The scope of an XCTest case: the file name of the bundle that defines its class.
        private func bundle(of testCase: XCTestCase) -> String? {
            let name = Bundle(for: Swift.type(of: testCase)).bundleURL.lastPathComponent
            return name.hasSuffix(".xctest") ? name : nil
        }

        private final class Observer: NSObject, XCTestObservation, @unchecked Sendable {
            private let lock = NSLock()
            private var current: String?
            func testCaseWillStart(_ testCase: XCTestCase) {
                let record = bundle(of: testCase).flatMap { scope in
                    components(of: testCase).map { (["B" + scope] + $0).joined(separator: "\u{1F}") }
                }
                lock.withLock { current = record }
            }
            func testCaseDidFinish(_ testCase: XCTestCase) { lock.withLock { current = nil } }
            var record: String? { lock.withLock { current } }
        }

        private let observer = Observer()

        @_cdecl("litmus_test_probe_init_v1")
        public func litmusTestProbeInit() {
            DispatchQueue.main.async { XCTestObservationCenter.shared.addTestObserver(observer) }
        }

        /// Writes the running test's record, NUL-terminated, into `buffer`: its length, or -1 when no test runs on this
        /// task or thread, or the record does not fit.
        @_cdecl("litmus_current_test_v1")
        public func litmusCurrentTest(_ buffer: UnsafeMutablePointer<CChar>, _ capacity: Int) -> Int {
            let record: String
            if let test = Test.current {
                record = (["M" + test.id.moduleName] + test.id.nameComponents).joined(separator: "\u{1F}")
            } else if let xctest = observer.record {
                record = xctest
            } else {
                return -1
            }
            let bytes = Array(record.utf8)
            guard capacity > 0, bytes.count < capacity, !bytes.contains(0) else { return -1 }
            for (index, byte) in bytes.enumerated() { unsafe buffer[index] = CChar(bitPattern: byte) }
            unsafe buffer[bytes.count] = 0
            return bytes.count
        }
        """#
}

/// The test targets of an `.xctestrun`, by the names a probe record carries: a Swift module (`ProductModuleName`) or a
/// bundle's file name (`TestBundlePath`'s last component). Both map to the target `-only-testing` takes
/// (`BlueprintName`).
struct TestTargetNames: Sendable, Equatable {
    var byModule: [String: String] = [:]
    var byBundle: [String: String] = [:]

    /// The names of every test target in an `.xctestrun` property list (format 1 or 2).
    static func of(_ plist: Any) -> TestTargetNames {
        var names = TestTargetNames()
        forEachDictionary(in: plist) { dictionary in
            guard let bundle = dictionary["TestBundlePath"] as? String,
                let target = dictionary["BlueprintName"] as? String, !target.isEmpty
            else { return }
            let file = (bundle as NSString).lastPathComponent
            if !file.isEmpty { names.byBundle[file] = target }
            if let module = dictionary["ProductModuleName"] as? String, !module.isEmpty {
                names.byModule[module] = target
            }
        }
        return names
    }

    /// Calls `body` with every dictionary of a property list, at most 64 levels deep.
    static func forEachDictionary(in plist: Any, _ body: ([String: Any]) -> Void) {
        func visit(_ value: Any, depth: Int) {
            guard depth <= 64 else { return }
            if let dictionary = value as? [String: Any] {
                body(dictionary)
                for child in dictionary.values { visit(child, depth: depth + 1) }
            } else if let array = value as? [Any] {
                for child in array { visit(child, depth: depth + 1) }
            }
        }
        visit(plist, depth: 0)
    }
}
