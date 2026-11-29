/-!
# Narrowing a mutant's test runs

How Litmus decides a mutant without running every test, and why that loses nothing.

For a mutant `m`:
- `C m`, the covering run: the tests of the test targets that can run `m`'s code (`Covering.close_exact`), in stages
  (the hostless targets, then the app-hosted ones); every test target when the project does not tell them all.
- `U m`, when known, the reaching units: the suites the control run saw evaluate `m`'s site (the per-test reach), in
  the same stages, with `reaching ⊆ U ⊆ C`. Unknown (`none`) when the site was evaluated outside any test, when no
  per-test reach was recorded, or when a stage of the units failed its control.

Litmus runs `U m` with `m` active; a failure is a kill. When it passes, the survivor is rechecked against `C m`
(`killedNarrowed`, `recheck`). The verdict of record is the full one: `C m` with `m` active (`killedFull`).

Two hypotheses carry the argument, both properties of the tests rather than of Litmus:
- `Inert`: a run in which no test evaluates `m`'s site behaves as the run without `m`. It follows from the schema (an
  inactive or unreached switch is the original code) and deterministic tests (the flaky probe leaves out those that are
  not).
- `Isolated`, used only for exactness: a run fails exactly when one of its tests fails alone (tests do not depend on
  one another). Litmus does not assume it for soundness: the recheck covers its failure.

The proofs:
- `no_lost_kill`: what the full run kills, narrowing kills.
- `narrowed_kill_genuine`: a narrowed kill is a detection (a run that passes without `m` and fails with it).
- `detecting_run_meets_covering`: every detecting run holds a test that reaches `m`, hence (with a sound covering set)
  a covering test: the tests left out could not have detected `m`.
- `covering_decides_suite`: under isolation, the covering tests decide the mutant as the whole suite would.
- `reaching_units_exact` and `narrowed_exact`: under isolation, the reaching units decide it as the full run would,
  and narrowing's verdict is the full one.
-/

namespace Litmus.Narrowing

variable {T M : Type}

/-- What a suite's runs show. -/
structure Suite (T M : Type) where
  /-- `fails R a`: running the tests `R` together, with mutant `a` active (`none`: none), at least one fails. -/
  fails : List T → Option M → Prop
  /-- `reaches t m`: running test `t` evaluates `m`'s site. -/
  reaches : T → M → Prop

/-- A run in which no test evaluates the mutant's site behaves as the run without the mutant. -/
def Inert (s : Suite T M) : Prop :=
  ∀ (R : List T) (m : M), (∀ t, t ∈ R → ¬ s.reaches t m) → (s.fails R (some m) ↔ s.fails R none)

/-- A run fails exactly when one of its tests fails alone. -/
def Isolated (s : Suite T M) : Prop :=
  ∀ (R : List T) (a : Option M), s.fails R a ↔ ∃ t, t ∈ R ∧ s.fails [t] a

/-- `R` detects `m`: it passes without the mutant and fails with it. -/
def Detects (s : Suite T M) (R : List T) (m : M) : Prop :=
  ¬ s.fails R none ∧ s.fails R (some m)

/-- A staged run: its stages run in order, each only when the ones before it passed, so it fails when one of its
stages fails (`Judge.stagedRun`: the hostless tests, then the app-hosted ones). -/
def runFails (s : Suite T M) (stages : List (List T)) (a : Option M) : Prop :=
  ∃ r, r ∈ stages ∧ s.fails r a

/-- The tests of a staged run. -/
def tests (stages : List (List T)) : List T := stages.flatten

/-- The full verdict: the covering run (`C m`, staged), with the mutant active, fails. -/
def killedFull (s : Suite T M) (C : M → List (List T)) (m : M) : Prop :=
  runFails s (C m) (some m)

/-- Litmus's verdict: with reaching units known (`U m = some u`, `Judge.selected`), their staged run, then, for a
survivor when `recheck` (`--recheck-survivors`, on by default), the covering run; the covering run alone when the units
are not known (`U m = none`). -/
def killedNarrowed (s : Suite T M) (C : M → List (List T)) (U : M → Option (List (List T))) (recheck : Bool)
    (m : M) : Prop :=
  match U m with
  | none => runFails s (C m) (some m)
  | some u => runFails s u (some m) ∨ (recheck = true ∧ runFails s (C m) (some m))

/-- What the full run kills, narrowing kills, with the recheck: it runs the covering run of every narrowed survivor. -/
theorem no_lost_kill (s : Suite T M) (C : M → List (List T)) (U : M → Option (List (List T))) (m : M) :
    killedFull s C m → killedNarrowed s C U true m := by
  intro h
  unfold killedNarrowed
  cases U m with
  | none => exact h
  | some u => exact Or.inr ⟨rfl, h⟩

/-- A narrowed kill is a detection when every stage it can come from passes without the mutant: the stages of the
reaching units (controlled by `Judge.controlSelections`) and of the covering run (a kill there is confirmed by
running its failing tests without the mutant, `RunSession+Confirm.swift`). -/
theorem narrowed_kill_genuine (s : Suite T M) (C : M → List (List T)) (U : M → Option (List (List T)))
    (recheck : Bool) (m : M)
    (hC : ∀ r, r ∈ C m → ¬ s.fails r none) (hU : ∀ u r, U m = some u → r ∈ u → ¬ s.fails r none) :
    killedNarrowed s C U recheck m → (∃ R, Detects s R m) := by
  unfold killedNarrowed
  cases hm : U m with
  | none => intro ⟨r, hr, hf⟩; exact ⟨r, hC r hr, hf⟩
  | some u =>
    intro h
    rcases h with ⟨r, hr, hf⟩ | ⟨_, r, hr, hf⟩
    · exact ⟨r, hU u r hm hr, hf⟩
    · exact ⟨r, hC r hr, hf⟩

/-- Every detecting run holds a test that evaluates the mutant's site. -/
theorem detecting_run_reaches (s : Suite T M) (hi : Inert s) {R : List T} {m : M} :
    Detects s R m → ∃ t, t ∈ R ∧ s.reaches t m := by
  intro ⟨hpass, hfail⟩
  apply Classical.byContradiction
  intro hnone
  have hno : ∀ t, t ∈ R → ¬ s.reaches t m := fun t ht hr => hnone ⟨t, ht, hr⟩
  exact hpass ((hi R m hno).mp hfail)

/-- With a sound covering set (every test that reaches the mutant is in its covering run), every detecting run holds a
covering test: the tests Litmus leaves out could not have detected the mutant. -/
theorem detecting_run_meets_covering (s : Suite T M) (hi : Inert s) (C : M → List (List T))
    (hsound : ∀ t m, s.reaches t m → t ∈ tests (C m)) {R : List T} {m : M} :
    Detects s R m → ∃ t, t ∈ R ∧ t ∈ tests (C m) := by
  intro hd
  have ⟨t, ht, hr⟩ := detecting_run_reaches s hi hd
  exact ⟨t, ht, hsound t m hr⟩

/-- A test that fails alone with the mutant, and passes alone without it, evaluates the mutant's site. -/
theorem failing_alone_reaches (s : Suite T M) (hi : Inert s) {t : T} {m : M}
    (hbase : ¬ s.fails [t] none) (hfail : s.fails [t] (some m)) : s.reaches t m := by
  have ⟨t', ht', hr⟩ := detecting_run_reaches s hi ⟨hbase, hfail⟩
  rw [List.mem_singleton] at ht'
  exact ht' ▸ hr

/-- Under isolation, a staged run fails exactly when one of its tests fails alone. -/
theorem runFails_isolated (s : Suite T M) (hiso : Isolated s) (stages : List (List T)) (a : Option M) :
    runFails s stages a ↔ ∃ t, t ∈ tests stages ∧ s.fails [t] a := by
  constructor
  · intro ⟨r, hr, hf⟩
    have ⟨t, ht, hft⟩ := (hiso r a).mp hf
    exact ⟨t, List.mem_flatten.mpr ⟨r, hr, ht⟩, hft⟩
  · intro ⟨t, ht, hft⟩
    have ⟨r, hr, htr⟩ := List.mem_flatten.mp ht
    exact ⟨r, hr, (hiso r a).mpr ⟨t, htr, hft⟩⟩

/-- Under isolation, the covering run decides the mutant as the whole suite `all` would, when every test passes alone
without it and the covering set is sound. -/
theorem covering_decides_suite (s : Suite T M) (hi : Inert s) (hiso : Isolated s) (C : M → List (List T))
    (hsound : ∀ t m, s.reaches t m → t ∈ tests (C m)) (all : List T) (m : M)
    (hsub : ∀ t, t ∈ tests (C m) → t ∈ all) (hbase : ∀ t, t ∈ all → ¬ s.fails [t] none) :
    s.fails all (some m) ↔ killedFull s C m := by
  unfold killedFull
  rw [runFails_isolated s hiso]
  constructor
  · intro h
    have ⟨t, ht, hft⟩ := (hiso all (some m)).mp h
    exact ⟨t, hsound t m (failing_alone_reaches s hi (hbase t ht) hft), hft⟩
  · intro ⟨t, ht, hft⟩
    exact (hiso all (some m)).mpr ⟨t, hsub t ht, hft⟩

/-- Under isolation, reaching units holding every covering test that reaches the mutant, within the covering tests,
decide it as the covering run does: running only them loses no kill. -/
theorem reaching_units_exact (s : Suite T M) (hi : Inert s) (hiso : Isolated s) (C : M → List (List T)) (m : M)
    (u : List (List T)) (hreach : ∀ t, t ∈ tests (C m) → s.reaches t m → t ∈ tests u)
    (hsub : ∀ t, t ∈ tests u → t ∈ tests (C m)) (hbase : ∀ t, t ∈ tests (C m) → ¬ s.fails [t] none) :
    runFails s u (some m) ↔ killedFull s C m := by
  unfold killedFull
  rw [runFails_isolated s hiso, runFails_isolated s hiso]
  constructor
  · intro ⟨t, ht, hft⟩; exact ⟨t, hsub t ht, hft⟩
  · intro ⟨t, ht, hft⟩
    exact ⟨t, hreach t ht (failing_alone_reaches s hi (hbase t ht) hft), hft⟩

/-- Under isolation, Litmus's verdict is the full verdict, with or without the recheck, for units chosen as above. -/
theorem narrowed_exact (s : Suite T M) (hi : Inert s) (hiso : Isolated s) (C : M → List (List T))
    (U : M → Option (List (List T))) (recheck : Bool) (m : M)
    (hunits : ∀ u, U m = some u →
      (∀ t, t ∈ tests (C m) → s.reaches t m → t ∈ tests u) ∧ (∀ t, t ∈ tests u → t ∈ tests (C m)))
    (hbase : ∀ t, t ∈ tests (C m) → ¬ s.fails [t] none) :
    killedNarrowed s C U recheck m ↔ killedFull s C m := by
  unfold killedNarrowed
  cases hm : U m with
  | none => exact Iff.rfl
  | some u =>
    have ⟨hreach, hsub⟩ := hunits u hm
    have hexact := reaching_units_exact s hi hiso C m u hreach hsub hbase
    constructor
    · intro h
      rcases h with h | ⟨_, h⟩
      · exact hexact.mp h
      · exact h
    · intro h; exact Or.inl (hexact.mpr h)

/-! ## The hypotheses can hold together with a kill: the theorems are not vacuous -/

/-- Two tests: `true` evaluates the mutated code and fails with it; `false` never does. -/
def sample : Suite Bool Unit where
  fails R a := ∃ t, t ∈ R ∧ t = true ∧ a = some ()
  reaches t _ := t = true

example : Inert sample ∧ Isolated sample ∧ killedFull sample (fun _ => [[false], [true]]) () ∧
    ¬ runFails sample [[false]] (some ()) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro R m hno
    constructor
    · intro ⟨t, ht, htrue, _⟩; exact absurd (htrue ▸ ht) (fun h => hno true h rfl)
    · intro ⟨_, _, _, hnone⟩; exact absurd hnone (by simp)
  · intro R a
    constructor
    · intro ⟨t, ht, htrue, ha⟩; exact ⟨t, ht, t, List.mem_singleton_self t, htrue, ha⟩
    · intro ⟨t, ht, t', ht', htrue, ha⟩
      rw [List.mem_singleton] at ht'
      exact ⟨t, ht, ht' ▸ htrue, ha⟩
  · exact ⟨[true], by simp, true, by simp, rfl, rfl⟩
  · intro ⟨r, hr, t, ht, htrue, _⟩
    simp at hr
    subst hr
    simp at ht
    exact absurd (ht.symm.trans htrue) (by simp)

end Litmus.Narrowing
