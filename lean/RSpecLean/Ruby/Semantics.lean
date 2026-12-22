namespace RSpecLean.Ruby

abbrev add (a b : Int) := a + b
abbrev sub (a b : Int) := a - b
abbrev mul (a b : Int) := a * b
abbrev neg (a : Int) := -a

abbrev lt (a b : Int) := decide (a < b)
abbrev le (a b : Int) := decide (a ≤ b)
abbrev gt (a b : Int) := decide (a > b)
abbrev ge (a b : Int) := decide (a ≥ b)
abbrev concat (a b : List Nat) := a ++ b
abbrev equal [DecidableEq α] (a b : α) := decide (a = b)
abbrev unequal [DecidableEq α] (a b : α) := decide (a ≠ b)

abbrev logicalNot (p : Bool) := !p
def choose (p : Bool) (yes no : Unit → α) : α := if p then yes () else no ()
def logicalAnd (p : Bool) (q : Unit → Bool) := choose p q (fun _ => false)
def logicalOr (p : Bool) (q : Unit → Bool) := choose p (fun _ => true) q
def binding (value : α) (body : α → β) := body value

def guarded (condition claim : Bool) : Prop := condition = true → claim = true
def reachable (condition : α → Bool) : Prop := ∃ x, condition x = true

@[simp] theorem guarded_true (p : Bool) : guarded true p ↔ p = true := by
  simp [guarded]

@[simp] theorem guarded_false (p : Bool) : guarded false p := by
  simp [guarded]

def abs (a : Int) : Int := if a < 0 then -a else a

theorem abs_of_neg {a : Int} (h : a < 0) : abs a = -a := ite_eq_left h
theorem abs_of_nonneg {a : Int} (h : 0 ≤ a) : abs a = a := ite_eq_right (by omega)

theorem abs_nonneg (a : Int) : 0 ≤ abs a := by
  unfold abs
  split <;> omega

theorem distance_eq_abs (a b : Int) :
    choose (ge a b) (fun _ => sub a b) (fun _ => sub b a) = abs (sub a b) := by
  simp only [choose, ge, decide_eq_true_eq, abs, sub]
  split <;> split <;> omega

theorem distance_comm (a b : Int) : abs (sub a b) = abs (sub b a) := by
  unfold abs sub
  split <;> split <;> omega

theorem distance_nonneg (a b : Int) : ge (abs (sub a b)) 0 = true :=
  decide_eq_true (abs_nonneg _)

end RSpecLean.Ruby
