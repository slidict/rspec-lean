import RSpecLean.Ruby.Semantics

open RSpecLean.Ruby

#guard abs (-18446744073709551616) == 18446744073709551616
#guard abs 0 == 0
#guard abs 7 == 7
#guard div 7 2 == 3 && mod 7 2 == 1
#guard div 7 (-2) == -4 && mod 7 (-2) == -1
#guard div (-7) 2 == -4 && mod (-7) 2 == 1
#guard div (-7) (-2) == 3 && mod (-7) (-2) == -1
#guard intMin 3 (-2) == -2 && intMax 3 (-2) == 3
#guard clamp 5 1 10 == 5 && clamp (-1) 1 10 == 1 && clamp 20 1 10 == 10
#guard between 5 1 10 == true && between 5 10 1 == false
#guard isZero 0 && !isZero 1 && isPositive 1 && !isPositive 0 && isNegative (-1) && !isNegative 0
#guard isEven (-2) && isEven 0 && isOdd (-1) && isOdd 3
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

-- Arrays of Integers: empty, boundary and duplicate cases checked against Ruby.
#guard arrayLength [] == 0
#guard arraySum [] == 0
#guard arrayEmpty [] && !arrayEmpty [0]
#guard arrayFetch [] 0 7 == 7
#guard arrayFetch [1, 2, 3] 0 9 == 1
#guard arrayFetch [1, 2, 3] 2 9 == 3
#guard arrayFetch [1, 2, 3] 3 9 == 9
#guard arrayFetch [1, 2, 3] (-1) 9 == 3
#guard arrayFetch [1, 2, 3] (-3) 9 == 1
#guard arrayFetch [1, 2, 3] (-4) 9 == 9
#guard arrayReverse [1, 2, 2, 3] == [3, 2, 2, 1]
#guard arrayConcat [1] [] == [1] && arrayConcat [] [] == []
#guard arrayInclude [] 0 == false && arrayInclude [0, 0] 0 == true
#guard arrayMap [1, 1, 2] (fun x => x * 2) == [2, 2, 4]
#guard arraySelect [3, -1, 3, 0] (fun x => gt x 0) == [3, 3]
#guard arrayReject [3, -1, 3, 0] (fun x => gt x 0) == [-1, 0]
#guard arrayCount [3, -1, 3, 0] (fun x => gt x 0) == 2
#guard arrayAny [] (fun x => gt x 0) == false
#guard arrayAll [] (fun x => gt x 0) == true
#guard arrayEqual [1, 2] [2, 1] == false && arrayUnequal [] [] == false

example (xs : List Int) : arrayLength (arrayReverse xs) = arrayLength xs := by
  simp only [arrayLength, arrayReverse, List.length_reverse]
example (index default : Int) :
    arrayFetch [] index default = default := arrayFetch_empty index default
