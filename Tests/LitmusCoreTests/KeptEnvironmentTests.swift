import Foundation
import Testing

@testable import LitmusCore

/// A subject's commands keep what its manifest reads when the caller names it. A CI job raises a type-check budget that a
/// manifest reads from the environment; scrubbed to the toolchain's variables, the unmutated build fell back to the
/// strict default and failed before any mutant ran (Aemi's nightly mutation job, 2026-12-04 to 06).
@Suite("The variables a subject's commands keep")
struct KeptEnvironmentTests {
    @Test func `named variables are kept with the toolchain's, and the list itself`() {
        let kept = BoundedExecutor.keptKeys([
            BoundedExecutor.keepEnvironmentVariable: "AEMI_TYPECHECK_BUDGET_MS, OTHER_FLAG,,"
        ])
        #expect(kept.isSuperset(of: ["AEMI_TYPECHECK_BUDGET_MS", "OTHER_FLAG", "TOOLCHAINS", "PATH"]))
        #expect(kept.contains(BoundedExecutor.keepEnvironmentVariable))
    }

    @Test func `the loader's variables and malformed names are never kept`() {
        let kept = BoundedExecutor.keptKeys([
            BoundedExecutor.keepEnvironmentVariable: "DYLD_INSERT_LIBRARIES,LD_PRELOAD,A=B,$(x)"
        ])
        #expect(kept.allSatisfy { !$0.hasPrefix("DYLD_") && !$0.hasPrefix("LD_") && !$0.contains("=") })
        #expect(!kept.contains("$(x)"))
    }

    @Test func `nothing beyond the toolchain's is kept unless named`() {
        #expect(BoundedExecutor.keptKeys([:]) == BoundedExecutor.keptKeys(["UNRELATED": "1"]))
        #expect(!BoundedExecutor.keptKeys([:]).contains("UNRELATED"))
    }
}
