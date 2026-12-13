; id: hasMeasuredMutants
; claim: formal contract and trap-freedom proof for QualityGate.hasMeasuredMutants(detected:undetected:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |detected| (_ BitVec 64))
(declare-const |undetected| (_ BitVec 64))

; obligation: hasMeasuredMutants_non_vacuity (preconditions of `QualityGate.hasMeasuredMutants(detected:undetected:)` are satisfiable (non-vacuous))
(push)
(assert (and (and (bvsge |detected| (_ bv0 64)) (bvsle |detected| (_ bv1000000000 64))) (and (bvsge |undetected| (_ bv0 64)) (bvsle |undetected| (_ bv1000000000 64)))))
(check-sat)
(pop)

; obligation: hasMeasuredMutants_trap-freedom_1 (checked `+` does not overflow)
(push)
(assert (and (and (and (bvsge |detected| (_ bv0 64)) (bvsle |detected| (_ bv1000000000 64))) (and (bvsge |undetected| (_ bv0 64)) (bvsle |undetected| (_ bv1000000000 64)))) (not (= (bvadd ((_ sign_extend 1) |detected|) ((_ sign_extend 1) |undetected|)) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |detected|) ((_ sign_extend 1) |undetected|))))))))
(check-sat)
(pop)

; obligation: hasMeasuredMutants_ensures_1 (postcondition `implies(result, detected + undetected > 0)` holds on all exit paths)
(push)
(assert (and (and (and (bvsge |detected| (_ bv0 64)) (bvsle |detected| (_ bv1000000000 64))) (and (bvsge |undetected| (_ bv0 64)) (bvsle |undetected| (_ bv1000000000 64)))) (not (=> (bvsgt (bvadd |detected| |undetected|) (_ bv0 64)) (bvsgt (bvadd |detected| |undetected|) (_ bv0 64))))))
(check-sat)
(pop)
