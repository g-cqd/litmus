/-!
# Covering test targets

Which test targets can run the code of a mutated file. The project is a graph: an edge `(a, b)` says that `a`
depends on `b`, so that running `a` can execute `b`'s code: a target's dependency, a product's targets, a test bundle's
host application. The sources are the targets that compile the file. A test target covers the file when a source is
reachable from it.

Litmus computes the covering set as a closure: start from the sources and add, round after round, every node with an
edge into the set, until a round adds nothing (`close`). This file proves that the closure is exactly the covering set
(`close_exact`), and that adding edges only adds nodes (`covers_mono`): an edge added where a dependency is unknown makes
the set larger, never smaller.

What no proof can give is that the edges are all there: that is the model's one assumption (see `docs/proofs.md`).
-/

namespace Litmus.Covering

set_option linter.unusedSectionVars false

variable {α : Type} [DecidableEq α]

/-- The dependency edges: `(a, b)` when `a` depends on `b`. -/
abbrev Graph (α : Type) := List (α × α)

/-- `Reaches g a b`: `b` is reachable from `a` through zero or more edges. -/
inductive Reaches (g : Graph α) : α → α → Prop
  | refl (a : α) : Reaches g a a
  | step {a b c : α} : (a, b) ∈ g → Reaches g b c → Reaches g a c

/-- `a` covers the sources: some source is reachable from it. -/
def Covers (g : Graph α) (sources : List α) (a : α) : Prop :=
  ∃ s, s ∈ sources ∧ Reaches g a s

/-- A set is closed when every node with an edge into it is in it. -/
def Closed (g : Graph α) (S : List α) : Prop :=
  ∀ a b, (a, b) ∈ g → b ∈ S → a ∈ S

/-- Every node of the set covers the sources. -/
def Witnessed (g : Graph α) (sources : List α) (S : List α) : Prop :=
  ∀ a, a ∈ S → Covers g sources a

/-- The edges into `S` from outside it. -/
def entering (g : Graph α) (S : List α) : Graph α :=
  g.filter (fun e => decide (e.2 ∈ S) && !decide (e.1 ∈ S))

/-- One round: `S` and every node with an edge into it. -/
def grow (g : Graph α) (S : List α) : List α :=
  S ++ (entering g S).map Prod.fst

/-- Rounds until one adds nothing, at most `fuel` of them. -/
def close (g : Graph α) : Nat → List α → List α
  | 0, S => S
  | n + 1, S => if entering g S = [] then S else close g n (grow g S)

/-! ## A closed set holding the sources holds every covering node -/

theorem mem_of_reaches {g : Graph α} {S : List α} (hc : Closed g S) :
    ∀ {a c : α}, Reaches g a c → c ∈ S → a ∈ S := by
  intro a c h
  induction h with
  | refl => exact id
  | step he _ ih => exact fun hcS => hc _ _ he (ih hcS)

theorem complete_of_closed {g : Graph α} {sources S : List α}
    (hs : ∀ s, s ∈ sources → s ∈ S) (hc : Closed g S) :
    ∀ a, Covers g sources a → a ∈ S := by
  intro a ⟨s, hsrc, hr⟩
  exact mem_of_reaches hc hr (hs s hsrc)

/-! ## Each round keeps the sources and adds only covering nodes -/

theorem mem_entering {g : Graph α} {S : List α} {e : α × α} :
    e ∈ entering g S ↔ e ∈ g ∧ e.2 ∈ S ∧ e.1 ∉ S := by
  simp [entering, List.mem_filter]

theorem subset_grow {g : Graph α} {S : List α} : ∀ a, a ∈ S → a ∈ grow g S := by
  intro a h
  simp [grow, h]

theorem witnessed_grow {g : Graph α} {sources S : List α} (hw : Witnessed g sources S) :
    Witnessed g sources (grow g S) := by
  intro a ha
  simp only [grow, List.mem_append, List.mem_map] at ha
  rcases ha with ha | ⟨e, he, rfl⟩
  · exact hw a ha
  · have ⟨hg, hin, _⟩ := mem_entering.mp he
    have ⟨s, hs, hr⟩ := hw e.2 hin
    exact ⟨s, hs, Reaches.step hg hr⟩

theorem closed_of_entering_nil {g : Graph α} {S : List α} (h : entering g S = []) : Closed g S := by
  intro a b hab hb
  apply Classical.byContradiction
  intro ha
  have : (a, b) ∈ entering g S := mem_entering.mpr ⟨hab, hb, ha⟩
  rw [h] at this
  exact List.not_mem_nil this

theorem close_subset {g : Graph α} : ∀ (n : Nat) (S : List α) (a : α), a ∈ S → a ∈ close g n S := by
  intro n
  induction n with
  | zero => intro S a h; exact h
  | succ n ih =>
    intro S a h
    simp only [close]
    split
    · exact h
    · exact ih _ a (subset_grow a h)

theorem close_witnessed {g : Graph α} {sources : List α} :
    ∀ (n : Nat) (S : List α), Witnessed g sources S → Witnessed g sources (close g n S) := by
  intro n
  induction n with
  | zero => intro S h; exact h
  | succ n ih =>
    intro S h
    simp only [close]
    split
    · exact h
    · exact ih _ (witnessed_grow h)

/-! ## Enough rounds: each round that adds something closes an edge for good -/

/-- The edges whose dependent is outside `S`: a round that adds something makes them fewer. -/
def open_ (g : Graph α) (S : List α) : Nat :=
  (g.filter (fun e => !decide (e.1 ∈ S))).length

theorem length_filter_le_of_imp {β : Type} (p q : β → Bool) :
    ∀ (l : List β), (∀ x, x ∈ l → q x = true → p x = true) → (l.filter q).length ≤ (l.filter p).length
  | [], _ => by simp
  | y :: ys, h => by
    have ih := length_filter_le_of_imp p q ys (fun x hx => h x (by simp [hx]))
    by_cases hq : q y = true
    · have hp := h y (by simp) hq
      simp [hq, hp]
      omega
    · have hq' : q y = false := by simpa using hq
      cases hp : p y <;> simp [hq', hp] <;> omega

theorem length_filter_lt {β : Type} (p q : β → Bool) :
    ∀ (l : List β), (∀ x, x ∈ l → q x = true → p x = true) →
      (∃ x, x ∈ l ∧ p x = true ∧ q x = false) → (l.filter q).length < (l.filter p).length
  | [], _, ⟨_, h, _⟩ => absurd h List.not_mem_nil
  | y :: ys, h, ⟨x, hx, hpx, hqx⟩ => by
    have h' : ∀ x, x ∈ ys → q x = true → p x = true := fun x hx => h x (by simp [hx])
    rcases List.mem_cons.mp hx with rfl | hx'
    · have hle := length_filter_le_of_imp p q ys h'
      simp [hpx, hqx]
      omega
    · have hlt := length_filter_lt p q ys h' ⟨x, hx', hpx, hqx⟩
      by_cases hq : q y = true
      · have hp := h y (by simp) hq
        simp [hq, hp]
        omega
      · have hq' : q y = false := by simpa using hq
        cases hp : p y <;> simp [hq', hp] <;> omega

theorem open_grow_lt {g : Graph α} {S : List α} (h : entering g S ≠ []) :
    open_ g (grow g S) < open_ g S := by
  unfold open_
  apply length_filter_lt
  · intro e _ hq
    simp only [Bool.not_eq_true', decide_eq_false_iff_not] at hq ⊢
    exact fun hS => hq (subset_grow _ hS)
  · obtain ⟨e, he⟩ := List.exists_mem_of_ne_nil _ h
    have ⟨hg, _, hout⟩ := mem_entering.mp he
    refine ⟨e, hg, by simp [hout], ?_⟩
    simp only [Bool.not_eq_false', decide_eq_true_eq]
    simp [grow]
    exact Or.inr ⟨e.2, he⟩

theorem close_entering_nil {g : Graph α} :
    ∀ (n : Nat) (S : List α), open_ g S < n → entering g (close g n S) = [] := by
  intro n
  induction n with
  | zero => intro S h; exact absurd h (Nat.not_lt_zero _)
  | succ n ih =>
    intro S h
    simp only [close]
    split
    · assumption
    · rename_i hne
      exact ih _ (Nat.lt_of_lt_of_le (open_grow_lt hne) (Nat.le_of_lt_succ h))

theorem open_le_length {g : Graph α} {S : List α} : open_ g S ≤ g.length :=
  List.length_filter_le _ _

/-! ## The closure is exactly the covering set -/

/-- With one round more than there are edges, the closure of the sources holds exactly the nodes that cover them. -/
theorem close_exact (g : Graph α) (sources : List α) (a : α) :
    a ∈ close g (g.length + 1) sources ↔ Covers g sources a := by
  constructor
  · intro h
    have hw : Witnessed g sources sources := fun s hs => ⟨s, hs, Reaches.refl s⟩
    exact close_witnessed _ _ hw a h
  · intro h
    have hnil := close_entering_nil (g := g) (g.length + 1) sources (Nat.lt_succ_of_le open_le_length)
    exact complete_of_closed (fun s hs => close_subset _ _ s hs) (closed_of_entering_nil hnil) a h

/-! ## More edges, more covering nodes -/

theorem reaches_mono {g g' : Graph α} (hsub : ∀ e, e ∈ g → e ∈ g') :
    ∀ {a b : α}, Reaches g a b → Reaches g' a b := by
  intro a b h
  induction h with
  | refl a => exact Reaches.refl a
  | step he _ ih => exact Reaches.step (hsub _ he) ih

/-- An edge added for a dependency that is not known keeps every covering node: over-approximating is safe. -/
theorem covers_mono {g g' : Graph α} (hsub : ∀ e, e ∈ g → e ∈ g') {sources : List α} {a : α} :
    Covers g sources a → Covers g' sources a := by
  intro ⟨s, hs, hr⟩
  exact ⟨s, hs, reaches_mono hsub hr⟩

end Litmus.Covering

namespace Litmus.Covering

/-! ## Not vacuous: the closure computes, on a graph with a cycle and a node that covers nothing -/

example : close [(1, 2), (2, 3), (3, 2), (4, 5)] 5 [3] = [3, 2, 1] := by decide

end Litmus.Covering
