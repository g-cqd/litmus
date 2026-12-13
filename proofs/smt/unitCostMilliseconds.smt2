; id: unitCostMilliseconds
; claim: formal contract and trap-freedom proof for Sharding.unitCostMilliseconds(_:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |nanos| (_ BitVec 64))

; obligation: unitCostMilliseconds_non_vacuity (preconditions of `Sharding.unitCostMilliseconds(_:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |nanos| (_ bv0 64)) (bvsle |nanos| (_ bv1000000000000000 64))))
(check-sat)
(pop)

; obligation: unitCostMilliseconds_trap-freedom_1 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |nanos| (_ bv0 64)) (bvsle |nanos| (_ bv1000000000000000 64))) (not (and (not (= (_ bv1000000 64) (_ bv0 64))) (not (and (= |nanos| #x8000000000000000) (= (_ bv1000000 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: unitCostMilliseconds_ensures_1 (postcondition `result >= 100` holds on all exit paths)
(push)
(assert (and (and (bvsge |nanos| (_ bv0 64)) (bvsle |nanos| (_ bv1000000000000000 64))) (not (bvsge (ite (bvslt (bvsdiv |nanos| (_ bv1000000 64)) (_ bv100 64)) (_ bv100 64) (bvsdiv |nanos| (_ bv1000000 64))) (_ bv100 64)))))
(check-sat)
(pop)
