import LitmusCore
import Testing

@Suite("Cross-Operator Equivalent-Mutant Subsumption")
struct MutantSubsumptionTests {
    @Test func `minimal subsumption drops provably duplicate cross-operator mutants while none preserves all`() throws {
        let source = """
            func check(_ x: Int, _ y: Int, _ flag: Bool) -> Int {
                if x < y { return 1 }
                if flag == true { return 2 }
                if flag != false { return 3 }
                if true { return 4 }
                return x == y ? 5 : 6
            }
            """
        let ops = MutationOperator.operators(upTo: .standard)
        let raw = try MutationPlanner.discover(in: source, path: "Check.swift", operators: ops, subsumption: .none)
        let minimal = try MutationPlanner.discover(
            in: source,
            path: "Check.swift",
            operators: ops,
            subsumption: .minimal
        )

        print(
            "LITMUS SUBSUMPTION: none=\(raw.sites.count) -> minimal=\(minimal.sites.count) (dropped=\(raw.sites.count - minimal.sites.count), skipped=\(minimal.skipped))"
        )
        #expect(minimal.sites.count < raw.sites.count)
        // `if x < y`, `if flag == true`, `if flag != false`, `if true`, `x == y ?` + `flag == true`/`flag != false` flipBoolean = 7 dropped!
        #expect(raw.sites.count - minimal.sites.count >= 6)
        #expect(minimal.skipped[MutationPlanner.subsumedMutantReason] == raw.sites.count - minimal.sites.count)

        // Ensure `!(x < y)` is dropped while boundary `x <= y` and complement `x >= y` survive.
        #expect(!minimal.sites.contains { $0.operatorID == .negateCondition && $0.original == "x < y" })
        #expect(minimal.sites.contains { $0.operatorID == .replaceRelational && $0.replacement == "x <= y" })
        #expect(minimal.sites.contains { $0.operatorID == .replaceRelational && $0.replacement == "x >= y" })

        // Ensure `flip-boolean` on `true` in `flag == true` is dropped because `flag != true` covers it identically.
        #expect(!minimal.sites.contains { $0.operatorID == .flipBoolean && $0.line == 3 })
        #expect(
            minimal.sites.contains {
                $0.operatorID == .replaceRelational && $0.line == 3 && $0.replacement == "flag != true"
            }
        )
    }

    @Test func `dominator prioritization places high-subsumption operators first & exposes structural arid defaults`()
        throws
    {
        let source = """
            func compute(_ a: Int, _ b: Int, _ ok: Bool) -> Int {
                let sum = a + b
                let flag = !ok
                if sum > 0 && flag { return 1 }
                return 0
            }
            """
        let ops = MutationOperator.operators(upTo: .experimental)
        let plan = try MutationPlanner.discover(in: source, path: "Compute.swift", operators: ops, subsumption: .none)
        let ordered = MutationPlanner.prioritizeDominators(plan.sites)
        #expect(ordered.count == plan.sites.count)
        let firstNegateOrReturn = ordered.firstIndex {
            $0.operatorID == .negateCondition || $0.operatorID == .returnConstant
        }
        let firstArith = ordered.firstIndex { $0.operatorID == .replaceArithmetic }
        if let firstNegateOrReturn, let firstArith {
            #expect(firstNegateOrReturn < firstArith)
        }
        #expect(MutationPlanner.defaultStructuralAridCalls.contains("print"))
        #expect(MutationPlanner.defaultStructuralAridCalls.contains("fatalError"))
    }
}
