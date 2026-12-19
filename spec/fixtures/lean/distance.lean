import RSpecLean.Ruby.Semantics

def fn_distance (v0 : Int) (v1 : Int) : Int :=
  (RSpecLean.Ruby.abs (RSpecLean.Ruby.sub v0 v1))

def obligation0 : Prop :=
  ∀ (v0 : Int) (v1 : Int), (RSpecLean.Ruby.equal (fn_distance v0 v1) (fn_distance v1 v0)) = true

def specification : Prop := obligation0
