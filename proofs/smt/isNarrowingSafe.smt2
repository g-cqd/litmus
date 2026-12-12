; id: isNarrowingSafe
; claim: formal contract and trap-freedom proof for Judge.isNarrowingSafe(selectedCount:totalCount:)
; expect: sat unsat
(set-logic QF_BV)
(declare-const |selectedCount| (_ BitVec 64))
(declare-const |totalCount| (_ BitVec 64))

; obligation: isNarrowingSafe_non_vacuity (preconditions of `Judge.isNarrowingSafe(selectedCount:totalCount:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |selectedCount| (_ bv0 64)) (bvsge |totalCount| |selectedCount|)))
(check-sat)
(pop)

; obligation: isNarrowingSafe_ensures_1 (postcondition `implies(result, selectedCount <= totalCount)` holds on all exit paths)
(push)
(assert (and (and (bvsge |selectedCount| (_ bv0 64)) (bvsge |totalCount| |selectedCount|)) (not (=> (bvsle |selectedCount| |totalCount|) (bvsle |selectedCount| |totalCount|)))))
(check-sat)
(pop)
