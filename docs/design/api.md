# Public API Design

This document defines the shared specification API, DSL, test-framework adapters, result semantics, initial Ruby subset, and trust boundary for `rspec-lean` and `minitest-lean`.

## Shared Architecture

The shared engine lives under `RSpecLean` (`lib/rspec_lean.rb`) and has no dependency on RSpec or Minitest:

- `RSpecLean::Specification`: immutable `Data.define` describing `target` (a `Class`), `method_name` (`Symbol`), `parameters` (ordered `name => type` mapping), `preconditions`, `postconditions`, and an optional `returns` expectation.
- `RSpecLean::Dsl::Specification`: evaluates the proof DSL block (`forall`, `requires`, `ensures`, `returns`) and raises `RSpecLean::SpecificationError` at definition time on invalid structure or mismatched block arity.
- `RSpecLean::Result`: immutable outcome with status (`proved`, `unproved`, `counterexample`, `unsupported`, `error`) and associated `counterexample`, `reason`, or `message`.
- `RSpecLean.configuration.verifier` and `RSpecLean.verify(spec)`: entry point invoking the configured verifier callable (defaulting to an `error` result until Lean verification is wired).

## Public API (RSpec and Minitest)

Both adapters build the exact same `RSpecLean::Specification` from the shared DSL:

- **RSpec** (`require "rspec/lean"`): `prove :method do ... end` inside an example group registers one example whose target is `described_class`.
- **Minitest** (`require "minitest/lean"`): `assert_proof TargetClass, :method do ... end` inside `Minitest::Assertions` verifies the method directly.

### Calculator Acceptance Example

Target class:

```ruby
class Calculator
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a
end
```

RSpec style:

```ruby
require "rspec/lean"

RSpec.describe Calculator do
  prove :add do
    forall a: Integer, b: Integer
    returns { |a, b| a + b }
  end

  prove :increment do
    forall a: Integer
    ensures { |r, a| r == a + 1 }
  end

  prove :max do
    forall a: Integer, b: Integer
    ensures { |r, a, b| r >= a && r >= b }
    ensures { |r, a, b| r == a || r == b }
  end

  prove :absolute do
    forall a: Integer
    ensures { |r| r >= 0 }
    ensures { |r, a| r == a || r == -a }
  end
end
```

Minitest style:

```ruby
require "minitest/autorun"
require "minitest/lean"

class CalculatorProofTest < Minitest::Test
  def test_calculator_proofs
    assert_proof Calculator, :add do
      forall a: Integer, b: Integer
      returns { |a, b| a + b }
    end

    assert_proof Calculator, :increment do
      forall a: Integer
      ensures { |r, a| r == a + 1 }
    end

    assert_proof Calculator, :max do
      forall a: Integer, b: Integer
      ensures { |r, a, b| r >= a && r >= b }
      ensures { |r, a, b| r == a || r == b }
    end

    assert_proof Calculator, :absolute do
      forall a: Integer
      ensures { |r| r >= 0 }
      ensures { |r, a| r == a || r == -a }
    end
  end
end
```

## Representative Cases and Expected Outcomes

- **Unconditional proof (`proved`)**: for all integers `a, b`, a method `x(a, b) = a + 1` satisfies `returns { |a, b| a + 1 }` (or `ensures { |r, a| r == a + 1 }`) across all `Integer` inputs and yields `proved`.
- **Property with a precondition (`proved`)**: for `def add(a, b) = a + b` with `requires { |a, b| b != 0 }` and `ensures { |r, a| r != a }`, excluding `b == 0` makes the postcondition hold and yields `proved` (without the precondition, `b == 0` would produce a `counterexample`).
- **Specification violation (`counterexample`)**: when a property does not hold (for example claiming `ensures { |r| r > 0 }` for `add` across all integers), the verifier yields `counterexample` with concrete violating inputs such as `{ a: 0, b: 0 }`.

## Verification Statuses

| Status | Guarantee / Meaning | RSpec / Minitest Outcome |
| --- | --- | --- |
| `proved` | Property formally proved in Lean 4 for all inputs satisfying preconditions | Pass |
| `unproved` | Proof could not be completed (for example solver timeout or tactic failure); falsity is not claimed | Failure naming `unproved` |
| `counterexample` | Concrete input values violate the specification | Failure naming `counterexample` and inputs |
| `unsupported` | Method or specification uses Ruby features outside the supported subset | Failure naming `unsupported` and reason (never skipped) |
| `error` | Configuration, toolchain, or execution failure prevented verification | Raises `RSpecLean::VerificationError` |

Only `proved` is a pass. Unsupported code is always reported as a test failure, never a skip.

## Supported Ruby Subset (Initial)

This subset applies to both target method bodies and specification clauses (`requires`, `ensures`, `returns`).

**Supported:**

- `Integer` (arbitrary precision, mapped to Lean `Int`)
- Arithmetic operators `+`, `-`, `*` and unary minus (`-x`)
- Comparisons (`<`, `<=`, `>`, `>=`) and equality / inequality (`==`, `!=`)
- Boolean operators `&&`, `||`, and `!`
- `if` / `else` conditionals (including ternary `? :`)
- Local variables
- Pure instance methods that read no instance variables

**Unsupported:**

- `Float`, `String`, and other types
- Dynamic dispatch and metaprogramming: `send`, `public_send`, `method_missing`, `define_method`
- Exceptions (`raise`), instance variables, and global variables
- I/O and any other method calls

## Trust Boundary

- The method source as loaded at verification time is what gets verified.
- Standard `Integer` operators are assumed not to be monkey-patched or redefined (a runtime check will be added later).
- Generated Lean proofs never use `sorry` or unverified axioms.
- Verification runs with no network access.

## Staged Expansion Plan

1. **Types**: additional core scalar types beyond `Integer`.
2. **Control flow**: richer branching, early returns, and bounded iteration.
3. **Collections**: arrays, hashes, and their pure operations.
