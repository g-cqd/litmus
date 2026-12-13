; id: isValidShardSelection
; claim: formal contract and trap-freedom proof for ShardSelection.isValidShardSelection(index:count:)
; expect: unsat
(set-logic QF_BV)
(declare-const |index| (_ BitVec 64))
(declare-const |count| (_ BitVec 64))

; obligation: isValidShardSelection_ensures_1 (postcondition `implies(result, index >= 1 && index <= count && count >= 1 && count <= 1024)` holds on all exit paths)
(push)
(assert (and true (not (=> (and (and (and (bvsge |count| (_ bv1 64)) (bvsle |count| (_ bv1024 64))) (bvsge |index| (_ bv1 64))) (bvsle |index| |count|)) (and (and (and (bvsge |index| (_ bv1 64)) (bvsle |index| |count|)) (bvsge |count| (_ bv1 64))) (bvsle |count| (_ bv1024 64)))))))
(check-sat)
(pop)
