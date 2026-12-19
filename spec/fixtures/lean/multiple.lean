import RSpecLean.Ruby.Semantics

def fn_distance (v0 : Int) (v1 : Int) : Int :=
  (RSpecLean.Ruby.abs (RSpecLean.Ruby.sub v0 v1))

def obligation0 : Prop :=
  ∀ (v0 : Int) (v1 : Int), let v2 := (fn_distance v0 v1); (RSpecLean.Ruby.ge v2 (0 : Int)) = true

def obligation1 : Prop :=
  ∀ (v0 : Int) (v1 : Int), let v2 := (fn_distance v0 v1); (RSpecLean.Ruby.ge v0 v1) = true → (RSpecLean.Ruby.equal v2 (RSpecLean.Ruby.sub v0 v1)) = true

def obligation2 : Prop :=
  ∃ (v0 : Int), RSpecLean.Ruby.reachable (fun (v1 : Int) => let v2 := (fn_distance v0 v1); (RSpecLean.Ruby.ge v0 v1))

def specification : Prop := obligation0 ∧ obligation1 ∧ obligation2
