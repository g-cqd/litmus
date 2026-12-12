; id: clampedMutationBatchSize
; claim: formal contract and trap-freedom proof for Judge.clampedMutationBatchSize(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |requested| (_ BitVec 64))

; obligation: clampedMutationBatchSize_ensures_1 (postcondition `result >= 1` holds on all exit paths)
(push)
(assert (or (and (bvslt |requested| (_ bv1 64)) (not (bvsge (_ bv1 64) (_ bv1 64)))) (and (and (not (bvslt |requested| (_ bv1 64))) (bvsgt |requested| (_ bv1024 64))) (not (bvsge (_ bv1024 64) (_ bv1 64)))) (and (and (not (bvslt |requested| (_ bv1 64))) (not (bvsgt |requested| (_ bv1024 64)))) (not (bvsge |requested| (_ bv1 64))))))
(check-sat)
(pop)

; obligation: clampedMutationBatchSize_ensures_2 (postcondition `result <= 1024` holds on all exit paths)
(push)
(assert (or (and (bvslt |requested| (_ bv1 64)) (not (bvsle (_ bv1 64) (_ bv1024 64)))) (and (and (not (bvslt |requested| (_ bv1 64))) (bvsgt |requested| (_ bv1024 64))) (not (bvsle (_ bv1024 64) (_ bv1024 64)))) (and (and (not (bvslt |requested| (_ bv1 64))) (not (bvsgt |requested| (_ bv1024 64)))) (not (bvsle |requested| (_ bv1024 64))))))
(check-sat)
(pop)
