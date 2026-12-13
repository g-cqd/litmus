; id: floorDurationNanos
; claim: formal contract and trap-freedom proof for Sharding.floorDurationNanos(_:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |nanos| (_ BitVec 64))

; obligation: floorDurationNanos_non_vacuity (preconditions of `Sharding.floorDurationNanos(_:)` are satisfiable (non-vacuous))
(push)
(assert (bvsge |nanos| (_ bv0 64)))
(check-sat)
(pop)

; obligation: floorDurationNanos_ensures_1 (postcondition `result >= 100_000_000` holds on all exit paths)
(push)
(assert (and (bvsge |nanos| (_ bv0 64)) (not (bvsge (ite (bvslt |nanos| (_ bv100000000 64)) (_ bv100000000 64) |nanos|) (_ bv100000000 64)))))
(check-sat)
(pop)

; obligation: floorDurationNanos_ensures_2 (postcondition `result >= nanos` holds on all exit paths)
(push)
(assert (and (bvsge |nanos| (_ bv0 64)) (not (bvsge (ite (bvslt |nanos| (_ bv100000000 64)) (_ bv100000000 64) |nanos|) |nanos|))))
(check-sat)
(pop)
