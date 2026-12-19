import RSpecLean.Ruby.Semantics

def fn_distance (v0 : Int) (v1 : Int) : Int :=
  (RSpecLean.Ruby.abs (RSpecLean.Ruby.sub v0 v1))

def obligation0 : Prop :=
  ∀ (v0 : Int) (v1 : Int), (RSpecLean.Ruby.ge v0 v1) = true → (RSpecLean.Ruby.equal (fn_distance v0 v1) (RSpecLean.Ruby.sub v0 v1)) = true

def specification : Prop := obligation0
