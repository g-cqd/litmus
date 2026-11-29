import Litmus

/-!
Test vectors for the Swift closure (analyzerkit `ReverseClosure.close`), computed by the closure `close_exact` proves
exact: one JSON object per line, `{"edges":[[a,b],…],"sources":[…],"closed":[…]}`, `closed` sorted. Litmus's
`ProofVectorTests` checks the Swift closure against every line; CI regenerates them and fails on a difference.
-/

open Litmus.Covering

/-- A linear congruential generator: the vectors are the same on every machine. -/
def lcg (state : Nat) : Nat := (state * 6364136223846793005 + 1442695040888963407) % 18446744073709551616

def take (state : Nat) (bound : Nat) : Nat × Nat :=
  let next := lcg state
  (next, (next / 65536) % bound)

def insertSorted (x : Nat) : List Nat → List Nat
  | [] => [x]
  | y :: ys => if x ≤ y then x :: y :: ys else y :: insertSorted x ys

def sortNat (l : List Nat) : List Nat := l.foldr insertSorted []

def json (l : List Nat) : String := "[" ++ ",".intercalate (l.map toString) ++ "]"

def vector (state : Nat) : Nat × String := Id.run do
  let mut s := state
  let (s1, nodes0) := take s 10
  s := s1
  let nodes := nodes0 + 1
  let (s2, count) := take s 25
  s := s2
  let mut edges : List (Nat × Nat) := []
  for _ in [0:count] do
    let (s3, a) := take s nodes
    let (s4, b) := take s3 nodes
    s := s4
    edges := edges ++ [(a, b)]
  let mut sources : List Nat := []
  for n in [0:nodes] do
    let (s5, pick) := take s 4
    s := s5
    if pick == 0 then sources := sources ++ [n]
  let closed := sortNat (close edges (edges.length + 1) sources).eraseDups
  let edgeText := "[" ++ ",".intercalate (edges.map fun (a, b) => s!"[{a},{b}]") ++ "]"
  (s, "{\"edges\":" ++ edgeText ++ ",\"sources\":" ++ json sources ++ ",\"closed\":" ++ json closed ++ "}")

def main : IO Unit := do
  let mut state := 20261129
  for _ in [0:500] do
    let (next, line) := vector state
    state := next
    IO.println line
