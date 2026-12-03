internal import Foundation

/// Controls static cross-operator equivalent-mutant subsumption during mutation planning
/// (Just et al., ISSTA 2012; Ammann–Delamaro–Offutt, ICST 2014).
///
/// - ``none``: Preserves all generated mutants without cross-operator subsumption.
/// - ``minimal``: Eliminates provably equivalent cross-operator duplicate mutants (default):
///   `!(a < b)` vs `a >= b`, `!x` `remove-negation` vs `negate-condition`, `a == true` `flip-boolean` vs `a != true`,
///   `!x.isEmpty` `remove-negation` vs `negate-is-empty`, and `return true` `flip-boolean` vs `return-constant`.
public enum MutantSubsumption: String, Codable, CaseIterable, Sendable {
    /// Keep all generated mutants without cross-operator subsumption.
    case none
    /// Eliminate provably equivalent cross-operator duplicate mutants (default).
    case minimal
}

extension MutationPlanner {
    /// Reason key recorded in `MutationPlan.skipped` when `--subsumption minimal` prunes equivalent duplicates.
    public static let subsumedMutantReason =
        "equivalent cross-operator mutant(s) pruned (--subsumption minimal)"

    /// Relational operator complements: swapping `op` to `complement[op]` is semantically identical to `!(lhs op rhs)`.
    private static let relationalComplement: [String: String] = [
        "<": ">=", "<=": ">", ">": "<=", ">=": "<", "==": "!=", "!=": "==",
    ]

    /// Applies static cross-operator subsumption according to `mode`, returning the surviving sites and the number
    /// of redundant/equivalent sites pruned.
    static func applySubsumption(_ sites: [Mutation], mode: MutantSubsumption) -> ([Mutation], Int) {
        guard mode == .minimal, sites.count > 1 else { return (sites, 0) }

        struct SpanKey: Hashable {
            let start: Int
            let end: Int
        }

        func isRelationalComplement(_ site: Mutation) -> Bool {
            guard site.operatorID == .replaceRelational else { return false }
            let orig = site.original
            let repl = site.replacement
            for (op, comp) in relationalComplement {
                let tokenOrig = " \(op) "
                let tokenComp = " \(comp) "
                if orig.contains(tokenOrig), repl.contains(tokenComp),
                    let range = orig.range(of: tokenOrig)
                {
                    var candidate = orig
                    candidate.replaceSubrange(range, with: tokenComp)
                    if candidate == repl { return true }
                }
            }
            return false
        }

        func isEqualityWithBoolLiteral(_ site: Mutation) -> Bool {
            let orig = site.original
            return orig.hasSuffix(" == true") || orig.hasSuffix(" == false")
                || orig.hasSuffix(" != true") || orig.hasSuffix(" != false")
                || orig.hasPrefix("true == ") || orig.hasPrefix("false == ")
                || orig.hasPrefix("true != ") || orig.hasPrefix("false != ")
        }

        func stripOuterParens(_ text: String) -> String {
            var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasPrefix("("), s.hasSuffix(")"), s.count >= 2 {
                var depth = 0
                var wrapsWhole = true
                let inner = s.dropFirst().dropLast()
                for ch in inner {
                    if ch == "(" {
                        depth += 1
                    } else if ch == ")" {
                        depth -= 1
                        if depth < 0 {
                            wrapsWhole = false
                            break
                        }
                    }
                }
                guard wrapsWhole, depth == 0 else { break }
                s = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return s
        }

        var dropIDs: Set<String> = []

        // Index sites by exact [start, end] span for O(1) cross-operator lookups.
        var bySpan: [SpanKey: [Mutation]] = [:]
        bySpan.reserveCapacity(sites.count)
        for site in sites {
            bySpan[SpanKey(start: site.start, end: site.end), default: []].append(site)
        }

        // Rule 1: Identical-span negation equivalence.
        // `negate-condition` / `swap-ternary` (`!(orig)`) is semantically identical to `remove-negation`,
        // `negate-is-empty`, `flip-boolean`, or `replace-relational` complement on the exact same span.
        for (_, group) in bySpan where group.count > 1 {
            let hasDirectNegationEquivalent = group.contains { site in
                switch site.operatorID {
                case .removeNegation, .negateIsEmpty, .flipBoolean:
                    return true
                case .replaceRelational:
                    return isRelationalComplement(site)
                default:
                    return false
                }
            }
            if hasDirectNegationEquivalent {
                for site in group
                where (site.operatorID == .negateCondition || site.operatorID == .swapTernary)
                    && site.replacement == "!(\(site.original))"
                {
                    dropIDs.insert(site.id)
                }
            }
        }

        // Rule 2: `lhs == true` / `lhs == false` / `lhs != true` / `lhs != false`.
        // Flipping the boolean literal operand (`flip-boolean`) produces the exact same truth value as
        // `replace-relational` (`==` <-> `!=`) on the enclosing equality expression.
        let equalitySites = sites.filter {
            $0.operatorID == .replaceRelational && isEqualityWithBoolLiteral($0)
        }
        if !equalitySites.isEmpty {
            for site in sites where site.operatorID == .flipBoolean {
                if equalitySites.contains(where: { outer in
                    outer.start <= site.start && site.end <= outer.end && outer.id != site.id
                }) {
                    dropIDs.insert(site.id)
                }
            }
        }

        // Rule 3: Double-negation equivalence inside `!expr` (`remove-negation` removes `!`).
        // - `!(a < b)`: removing `!` ≡ replacing `<` with its complement `>=`.
        // - `!x.isEmpty`: removing `!` ≡ `negate-is-empty` turning `x.isEmpty` into `!x.isEmpty`.
        // - `!true` / `!false`: removing `!` ≡ `flip-boolean`.
        let removeNegationSites = sites.filter { $0.operatorID == .removeNegation }
        if !removeNegationSites.isEmpty {
            for outer in removeNegationSites where !dropIDs.contains(outer.id) {
                let unwrapped = stripOuterParens(outer.replacement)
                for inner in sites
                where inner.id != outer.id && !dropIDs.contains(inner.id)
                    && outer.start < inner.start && inner.end <= outer.end
                {
                    guard stripOuterParens(inner.original) == unwrapped else { continue }
                    switch inner.operatorID {
                    case .replaceRelational where isRelationalComplement(inner):
                        dropIDs.insert(inner.id)
                    case .negateIsEmpty, .flipBoolean:
                        dropIDs.insert(inner.id)
                    default:
                        break
                    }
                }
            }
        }

        // Rule 4: `return true` / `return false` equivalence between `flip-boolean` and `return-constant`/`return-boundary`.
        var flipBoolBySpan: [SpanKey: String] = [:]
        for site in sites where site.operatorID == .flipBoolean && !dropIDs.contains(site.id) {
            flipBoolBySpan[SpanKey(start: site.start, end: site.end)] = site.replacement
        }
        if !flipBoolBySpan.isEmpty {
            for site in sites
            where (site.operatorID == .returnConstant || site.operatorID == .returnBoundary)
                && !dropIDs.contains(site.id)
            {
                if let flipped = flipBoolBySpan[SpanKey(start: site.start, end: site.end)],
                    site.replacement == flipped
                {
                    dropIDs.insert(site.id)
                }
            }
        }

        guard !dropIDs.isEmpty else { return (sites, 0) }
        let kept = sites.filter { !dropIDs.contains($0.id) }
        return (kept, dropIDs.count)
    }

    /// Structural AST arid-call defaults (Petrović & Ivanković, ICSE-SEIP 2018, *State of Mutation
    /// Testing at Google*): calls whose return values / side effects exist purely for logging,
    /// diagnostics, or fatal traps and therefore produce unproductive mutants.
    public static let defaultStructuralAridCalls: Set<String> = [
        "print", "debugPrint", "dump", "NSLog", "os_log",
        "assertionFailure", "preconditionFailure", "fatalError",
    ]

    /// Orders mutants by static dominator-mutant subsumption strength (Kurtz, Ammann, Offutt et al.,
    /// ESEC/FSE 2016: *Analyzing the Validity of Selective Mutation with Dominator Mutants*) so
    /// fail-fast mutation runs execute high-dominance condition/return/logical mutants before weaker
    /// arithmetic/constant mutations, preserving deterministic source order within each tier.
    public static func prioritizeDominators(_ sites: [Mutation]) -> [Mutation] {
        func tier(_ op: MutationOperator) -> Int {
            switch op {
            case .negateCondition, .returnConstant, .removeCall, .emptyBody, .emptyClosureBody:
                return 0
            case .replaceLogical, .replaceRelational, .removeNegation, .negateIsEmpty, .swapTernary:
                return 1
            case .replaceArithmetic, .flipBoolean, .returnBoundary:
                return 2
            default:
                return 3
            }
        }
        return sites.enumerated().sorted { lhs, rhs in
            let tl = tier(lhs.element.operatorID)
            let tr = tier(rhs.element.operatorID)
            return tl != tr ? tl < tr : lhs.offset < rhs.offset
        }.map(\.element)
    }
}
