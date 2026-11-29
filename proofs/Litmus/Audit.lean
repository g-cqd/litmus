import Litmus.Covering
import Litmus.Narrowing

/-! The axioms the headline theorems rest on: Lean's standard three, or fewer. A new axiom, or a `sorry`
(`sorryAx`), changes this output and fails the build. -/

/-- info: 'Litmus.Covering.close_exact' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Litmus.Covering.close_exact

/-- info: 'Litmus.Covering.covers_mono' does not depend on any axioms -/
#guard_msgs in
#print axioms Litmus.Covering.covers_mono

/-- info: 'Litmus.Narrowing.no_lost_kill' does not depend on any axioms -/
#guard_msgs in
#print axioms Litmus.Narrowing.no_lost_kill

/-- info: 'Litmus.Narrowing.narrowed_kill_genuine' does not depend on any axioms -/
#guard_msgs in
#print axioms Litmus.Narrowing.narrowed_kill_genuine

/-- info: 'Litmus.Narrowing.detecting_run_meets_covering' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Litmus.Narrowing.detecting_run_meets_covering

/-- info: 'Litmus.Narrowing.covering_decides_suite' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Litmus.Narrowing.covering_decides_suite

/-- info: 'Litmus.Narrowing.reaching_units_exact' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Litmus.Narrowing.reaching_units_exact

/-- info: 'Litmus.Narrowing.narrowed_exact' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Litmus.Narrowing.narrowed_exact

