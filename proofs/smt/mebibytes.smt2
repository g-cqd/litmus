; id: mebibytes
; claim: formal contract and trap-freedom proof for StopRule.mebibytes(_:)
; expect: sat unsat unsat unsat
(set-logic QF_BV)
(declare-const |bytes| (_ BitVec 64))

; obligation: mebibytes_non_vacuity (preconditions of `StopRule.mebibytes(_:)` are satisfiable (non-vacuous))
(push)
(assert (bvsge |bytes| (_ bv0 64)))
(check-sat)
(pop)

; obligation: mebibytes_trap-freedom_1 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (bvsge |bytes| (_ bv0 64)) (not (and (not (= (_ bv1048576 64) (_ bv0 64))) (not (and (= |bytes| #x8000000000000000) (= (_ bv1048576 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: mebibytes_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (bvsge |bytes| (_ bv0 64)) (not (bvsge (bvsdiv |bytes| (_ bv1048576 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: mebibytes_ensures_2 (postcondition `result <= bytes` holds on all exit paths)
(push)
(assert (and (bvsge |bytes| (_ bv0 64)) (not (bvsle (bvsdiv |bytes| (_ bv1048576 64)) |bytes|))))
(check-sat)
(pop)
