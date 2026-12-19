# Public API design

A proof declares a property over every value of each input type. This stage checks
declarations and records source locations. Parsing and Lean verification come later.

## Shared architecture

Both gems load `rspec_lean` once by feature name. Each adapter builds an immutable
`RSpecLean::Specification` containing the target class, method symbol, ordered
parameter types, original block, syntax and declaration location (file and line).
Equality requires the same block object and matching fields. The block supplies
identity and source location only. The parser will read its source. The verifier
never executes the block or samples inputs.

`RSpecLean::Outcome` evaluates the declaration through `RSpecLean.verify`.
A callable set via `RSpecLean.configure { |config| config.verifier = verifier }`
receives the specification and returns an `RSpecLean::Result`.

## Public API for RSpec and Minitest

The official forms are `prove :m, arg: Type do |arg|` and
`assert_proof Class, :m, arg: Type do |arg|`. The target must be a class and
the method a public instance method with only required positional arguments.
Keyword names, order and count must match both the method and the block.
Each type must be a class. The required block accepts positional parameters
reported as `:opt` or `:req` by Ruby. Invalid declarations raise
`RSpecLean::SpecificationError` immediately.

RSpec uses `described_class` and registers one example named `proves #m` at
the call site. Positional symbols such as `:focus` are tags. Every keyword
declares an input. Minitest checks the declaration when the assertion runs.

### Calculator acceptance example

```ruby
class Calculator
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a

  def distance(a, b)
    if a >= b
      a - b
    else
      b - a
    end
  end
end
```

### RSpec

```ruby
require "rspec/lean"

RSpec.describe Calculator do
  prove :add, a: Integer, b: Integer do |a, b|
    expect(subject.add(a, b)).to eq(a + b)
  end

  prove :increment, a: Integer do |a|
    expect(subject.increment(a)).to eq(a + 1)
  end

  prove :max, a: Integer, b: Integer do |a, b|
    result = subject.max(a, b)
    expect(result).to be >= a
    expect(result).to be >= b
    expect(result == a || result == b).to eq(true)
  end

  prove :absolute, a: Integer do |a|
    expect(subject.absolute(a)).to eq(a) if a >= 0
  end

  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end
end
```

### Minitest

```ruby
require "minitest/autorun"
require "minitest/lean"

class CalculatorProofTest < Minitest::Test
  def test_add
    assert_proof Calculator, :add, a: Integer, b: Integer do |a, b|
      assert_equal(a + b, Calculator.new.add(a, b))
    end
  end

  def test_increment
    assert_proof Calculator, :increment, a: Integer do |a|
      assert_equal(a + 1, Calculator.new.increment(a))
    end
  end

  def test_max
    assert_proof Calculator, :max, a: Integer, b: Integer do |a, b|
      result = Calculator.new.max(a, b)
      assert_operator(result, :>=, a)
      assert_operator(result, :>=, b)
      assert(result == a || result == b)
    end
  end

  def test_absolute
    assert_proof Calculator, :absolute, a: Integer do |a|
      assert_equal(a, Calculator.new.absolute(a)) if a >= 0
    end
  end

  def test_distance
    assert_proof Calculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, Calculator.new.distance(a, b))
    end
  end
end
```

## Representative cases and expected outcomes

Each cell gives the expected distance for one pair. These 16 cases cover
both branches and equality.

| a / b | -1 | 0 | 1 | 2 |
| --- | --- | --- | --- | --- |
| -1 | 0 | 1 | 2 | 3 |
| 0 | 1 | 0 | 1 | 2 |
| 1 | 2 | 1 | 0 | 1 |
| 2 | 3 | 2 | 1 | 0 |

The single distance expectation covers all integer pairs. Adding
`return 0 if a == 1_000_000 && b == 0` at the start of `distance` passes
all 16 cases but must never prove. The correct distance there is 1,000,000.

## Verification statuses

| Result | Meaning | Outcome |
| --- | --- | --- |
| `proved` | Every obligation holds | Pass |
| `unproved` | Proof incomplete, truth unknown | Failure |
| `counterexample` | Concrete inputs violate a property | Failure with inputs |
| `unsupported` | Feature or verifier unavailable | Failure with reason |
| `error` | Configuration or execution failed | Raise `RSpecLean::VerificationError` |

A missing verifier callable (including an explicit `nil`), a return value other
than `RSpecLean::Result`, or a `StandardError` from the verifier raises
`RSpecLean::VerificationError`. The original exception remains available as
`cause` when the verifier raises.

Failures include the verifier message and use an RSpec expectation failure or
`Minitest::Assertion`. Only `proved` passes. The default verifier returns
`unsupported` with “Lean verification is not implemented yet”. This fails the
test without skipping it. Non-Integer declarations are accepted but yield
`unsupported` before calling the verifier.

## Supported Ruby subset

The following rules govern the planned parser. Expressions are pure and use
Integer literals, `+`, `-`, `*`, unary `-`, comparisons, `==`, `!=`, `&&`, `||`,
`!`, local variables and assignment. Only Integer receivers support `abs`.
Conditional expressions include the ternary form. Preconditions use
`if`/`elsif`/`else` or modifier `if`. A guarded expectation proves only the
implication from its branch condition. The absolute example says nothing
about negative inputs.

**Design decision.** A guard satisfied by no input fails verification to
prevent vacuous success.

Each expectation or assertion creates an independent proof obligation.
All must hold. A block without an expectation or assertion is rejected.

| RSpec | Minitest | Meaning |
| --- | --- | --- |
| `expect(x).to eq(y)` | `assert_equal(y, x)` | Integer equality |
| `expect(x).to be >= y` | `assert_operator(x, :>=, y)` | Integer x is at least y |
| `expect(x).to be > y` | `assert_operator(x, :>, y)` | Integer x exceeds y |
| `expect(x).to be <= y` | `assert_operator(x, :<=, y)` | Integer x is at most y |
| `expect(x).to be < y` | `assert_operator(x, :<, y)` | Integer x is less than y |
| `expect(x).to be == y` | `assert_operator(x, :==, y)` | Integer equality |
| `expect(p).to eq(true)` | `assert(p)` | Boolean expression p is true |

The parser rejects all other matchers, matcher blocks, assertions and calls
beyond the target method and supported Integer operations. Unsupported syntax
is never ignored or executed.

## Trust boundary

RSpec `subject` and Minitest `Class.new` are syntactic receivers for a stateless
instance method. Verification creates no instance. Reject custom subjects,
shared context imports, mocks, setup hooks, instance variables, dynamic dispatch
and initialization logic. Literal `let` names unrelated to the receiver are allowed.
Verification checks the owners and native implementations of Integer and Boolean
operators, including inherited equality and negation. It rejects replacements.
MRI may expose a native numeric operation through a VM delegate to C.
Custom input classes are outside scope.

Proofs concern the loaded method source and rely on faithful translation of
standard Ruby Integer semantics. Lean must check generated proofs offline
without `sorry` or unverified axioms. A configured verifier is trusted to
report its result honestly.

## Staged expansion plan

1. Record declarations, validate signatures and map results in both frameworks.
2. Parse method and block source, reject unsupported constructs and check core methods.
3. Translate obligations and guard satisfiability checks to Lean and check proofs.
4. Extend the same natural syntax to String values, interpolation, `nil` returns
   and `between?`. All four are outside the initial subset.
