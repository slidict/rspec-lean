import RSpecLean.Ruby.Semantics

open RSpecLean.Ruby

#guard abs (-18446744073709551616) == 18446744073709551616
#guard abs 0 == 0
#guard abs 7 == 7
#guard binding (add 3 4) (fun x => choose (gt x 0) (fun _ => mul x x) (fun _ => neg x)) == 49

example (q : Unit → Bool) : logicalAnd false q = false := rfl
example (q : Unit → Bool) : logicalOr true q = true := rfl
example (q : Unit → Bool) : logicalAnd true q = q () := rfl
example (q : Unit → Bool) : logicalOr false q = q () := rfl
example (p : Bool) : logicalNot (logicalNot p) = p := by cases p <;> rfl
example (x : Int) : guarded (ge x 0) (equal (abs x) x) := by
  intro h
  exact decide_eq_true (abs_of_nonneg (of_decide_eq_true h))
example : reachable (fun x => ge x 0) := ⟨0, rfl⟩
example : ¬ reachable (fun x => lt x x) := by simp [reachable, lt]
example (a b : Int) : equal (abs (sub a b)) (abs (sub b a)) = true :=
  decide_eq_true (distance_comm a b)

theorem RubyTests.calculator_distance (a b : Int) :
    choose (ge a b) (fun _ => sub a b) (fun _ => sub b a) = abs (sub a b) :=
  distance_eq_abs a b
