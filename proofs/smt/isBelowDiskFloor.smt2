; id: isBelowDiskFloor
; claim: formal contract and trap-freedom proof for StopRule.isBelowDiskFloor(available:floorBytes:)
; expect: sat unsat
(set-logic QF_BV)
(declare-const |available| (_ BitVec 64))
(declare-const |floorBytes| (_ BitVec 64))

; obligation: isBelowDiskFloor_non_vacuity (preconditions of `StopRule.isBelowDiskFloor(available:floorBytes:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |available| (_ bv0 64)) (bvsge |floorBytes| (_ bv0 64))))
(check-sat)
(pop)

; obligation: isBelowDiskFloor_ensures_1 (postcondition `implies(result, floorBytes > 0 && available < floorBytes)` holds on all exit paths)
(push)
(assert (and (and (bvsge |available| (_ bv0 64)) (bvsge |floorBytes| (_ bv0 64))) (not (=> (and (bvsgt |floorBytes| (_ bv0 64)) (bvslt |available| |floorBytes|)) (and (bvsgt |floorBytes| (_ bv0 64)) (bvslt |available| |floorBytes|))))))
(check-sat)
(pop)
