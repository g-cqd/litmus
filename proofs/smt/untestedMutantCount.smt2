; id: untestedMutantCount
; claim: formal contract and trap-freedom proof for Judge.untestedMutantCount(total:tested:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |total| (_ BitVec 64))
(declare-const |tested| (_ BitVec 64))

; obligation: untestedMutantCount_non_vacuity (preconditions of `Judge.untestedMutantCount(total:tested:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |total| (_ bv0 64)) (bvsge |tested| (_ bv0 64)) (bvsle |tested| |total|)))
(check-sat)
(pop)

; obligation: untestedMutantCount_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |total| (_ bv0 64)) (bvsge |tested| (_ bv0 64)) (bvsle |tested| |total|)) (not (= (bvsub ((_ sign_extend 1) |total|) ((_ sign_extend 1) |tested|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |total|) ((_ sign_extend 1) |tested|))))))))
(check-sat)
(pop)

; obligation: untestedMutantCount_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |total| (_ bv0 64)) (bvsge |tested| (_ bv0 64)) (bvsle |tested| |total|)) (not (bvsge (bvsub |total| |tested|) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: untestedMutantCount_ensures_2 (postcondition `result <= total` holds on all exit paths)
(push)
(assert (and (and (bvsge |total| (_ bv0 64)) (bvsge |tested| (_ bv0 64)) (bvsle |tested| |total|)) (not (bvsle (bvsub |total| |tested|) |total|))))
(check-sat)
(pop)

; obligation: untestedMutantCount_ensures_3 (postcondition `tested + result == total` holds on all exit paths)
(push)
(assert (and (and (bvsge |total| (_ bv0 64)) (bvsge |tested| (_ bv0 64)) (bvsle |tested| |total|)) (not (= (bvadd |tested| (bvsub |total| |tested|)) |total|))))
(check-sat)
(pop)
