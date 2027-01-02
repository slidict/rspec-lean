namespace RSpecLean.Ruby

abbrev add (a b : Int) := a + b
abbrev sub (a b : Int) := a - b
abbrev mul (a b : Int) := a * b
abbrev div (a b : Int) := Int.fdiv a b
abbrev mod (a b : Int) := Int.fmod a b
abbrev neg (a : Int) := -a
abbrev intMin (a b : Int) : Int := if a ≤ b then a else b
abbrev intMax (a b : Int) : Int := if a ≥ b then a else b
def clamp (x lo hi : Int) : Int := if x < lo then lo else if x > hi then hi else x
abbrev between (x lo hi : Int) : Bool := decide (lo ≤ x ∧ x ≤ hi)
abbrev isZero (a : Int) : Bool := decide (a = 0)
abbrev isPositive (a : Int) : Bool := decide (a > 0)
abbrev isNegative (a : Int) : Bool := decide (a < 0)
abbrev isEven (a : Int) : Bool := decide (Int.fmod a 2 = 0)
abbrev isOdd (a : Int) : Bool := decide (Int.fmod a 2 ≠ 0)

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

theorem div_mod_identity (a b : Int) : b * div a b + mod a b = a :=
  Int.mul_fdiv_add_fmod a b

theorem mod_bounds_of_pos (a : Int) {b : Int} (h : 0 < b) : 0 ≤ mod a b ∧ mod a b < b :=
  ⟨Int.fmod_nonneg_of_pos a h, Int.fmod_lt_of_pos a h⟩

/-! Arrays of Integers: Ruby `Array` operations on their supported domains.
Iterations take the block as a function and never mutate the receiver. -/

abbrev arrayLength (xs : List Int) : Int := xs.length
abbrev arraySum (xs : List Int) : Int := xs.sum
abbrev arrayEmpty (xs : List Int) : Bool := xs.isEmpty
abbrev arrayReverse (xs : List Int) : List Int := xs.reverse
abbrev arrayConcat (xs ys : List Int) : List Int := xs ++ ys
abbrev arrayEqual (xs ys : List Int) : Bool := decide (xs = ys)
abbrev arrayUnequal (xs ys : List Int) : Bool := decide (xs ≠ ys)
abbrev arrayInclude (xs : List Int) (x : Int) : Bool := decide (x ∈ xs)

/-- The value of `Array#fetch(index, default)` for a signed C `long` index.
The prover separately checks that conversion to `long` succeeds. A negative
index counts from the end, and an index outside the array gives the default. -/
def arrayFetch (xs : List Int) (index default : Int) : Int :=
  let position := if index < 0 then index + xs.length else index
  if position < 0 then default else xs.getD position.toNat default

abbrev arrayMap (xs : List Int) (f : Int → Int) : List Int := xs.map f
abbrev arraySelect (xs : List Int) (p : Int → Bool) : List Int := xs.filter p
abbrev arrayReject (xs : List Int) (p : Int → Bool) : List Int := xs.filter (fun x => !p x)
abbrev arrayCount (xs : List Int) (p : Int → Bool) : Int := xs.countP p
abbrev arrayAny (xs : List Int) (p : Int → Bool) : Bool := xs.any p
abbrev arrayAll (xs : List Int) (p : Int → Bool) : Bool := xs.all p

theorem arrayFetch_empty (index default : Int) : arrayFetch [] index default = default := by
  unfold arrayFetch
  split <;> simp

theorem arrayFetch_of_ge_length (xs : List Int) {index : Int} (default : Int)
    (h : (xs.length : Int) ≤ index) : arrayFetch xs index default = default := by
  unfold arrayFetch
  have : ¬ index < 0 := by omega
  have not_before : ¬ index < 0 := this
  simp only [not_before, ite_false]
  simp [List.getD_eq_getElem?_getD, List.getElem?_eq_none (show xs.length ≤ index.toNat by omega)]

end RSpecLean.Ruby
