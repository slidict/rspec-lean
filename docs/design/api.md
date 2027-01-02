# Public API design

A proof declares a property over every value of each input type. For `String`
these are the plain strings defined in
[Strings, booleans and optional results](#strings-booleans-and-optional-results),
not instances of subclasses. The default verifier checks the property with Lean.

## Shared architecture

Both gems load `rspec_lean` once by feature name. Each adapter builds an immutable
`RSpecLean::Specification` containing the target class or module, method symbol,
method kind (`:instance` or `:singleton`), ordered parameter types, original block,
syntax and declaration location (file and line).
Equality requires the same block object and matching fields. The block supplies
identity and source location only. The parser will read its source. The verifier
never executes the block, instantiates the target class, or invokes user
methods; any pre-proof counterexample search evaluates the IR purely inside the
gem.

`RSpecLean::Outcome` evaluates the declaration through `RSpecLean.verify`.
A callable set via `RSpecLean.configure { |config| config.verifier = verifier }`
receives the specification and returns an `RSpecLean::Result`.

The default verifier is `RSpecLean::Verifier`. It resolves the method and reads
its source, parses it with Prism, transforms it to IR and type-checks it. It
then checks that the IR can be expressed as Lean statements
(`RSpecLean::Generator::TheoremGenerator`); the generated text is discarded.
`RSpecLean::Prover::Runner` receives the IR theorem and translates it itself
through its strategy, so Lean proves the strategy's source, not the generated
`RSpecLean.Ruby` statements (see [Lean proofs](../prover.md)). `config.lean` names the Lean executable
(default `lean` on PATH; if absent, the pinned official release is automatically
downloaded, SHA-256 verified, and cached in `config.cache_dir` / `RSPEC_LEAN_CACHE_DIR`
unless `config.auto_download = false` or `RSPEC_LEAN_OFFLINE=1`, and its loaded files are
hashed again against a pinned digest each time it is used), `config.timeout`
limits each Lean proof run in seconds (default 10), `config.startup_timeout`
separately limits Lean's initial startup warm-up in seconds (default 60, or `config.timeout` when that is longer) so
cold startup time is not counted toward `config.timeout`, `config.download_timeout`
limits a first-time download in seconds (default `nil`, no overall limit), and `RSpecLean.install_lean!`
pre-populates the cache for offline CI. Only the prover starts processes or writes temporary files.

Both gems ship `lib/rspec_lean`. `require "rspec_lean"` loads neither framework.
`require "rspec/lean"` loads RSpec and `rspec_lean/adapters/rspec`;
`require "minitest/lean"` loads Minitest and `rspec_lean/adapters/minitest`.
Each entry point checks that its version matches the shared code first.

## Public API for RSpec and Minitest

The official forms are:

- Public instance methods: `prove :m, arg: Type do |arg|` and
  `assert_proof Class, :m, arg: Type do |arg|`
- Public class methods (`def self.m`, `class << self`) and `module_function`:
  `prove ".m", arg: Type do |arg|` and
  `assert_proof ClassOrModule, ".m", arg: Type do |arg|`

For instance methods (`:m`), the target must be a `Class` and the method a
public instance method. For singleton methods (`".m"`), the target must be a
`Class` or `Module` and the method a public singleton method (class method or
`module_function`). Methods may take only required positional (`:req`) and
required keyword (`:keyreq`) parameters; optional parameters, splats, keyword
splats, `**nil`, destructuring, forwarding (`...`), and block parameters are
rejected. Keyword names, order and count in the declaration must match both the
method signature and the block. Each type must be a class, or a one-element
array holding a class: `xs: [Integer]` declares an Array of Integers (see
[Arrays of Integers](collections.md)). The required block always accepts
positional parameters reported as `:opt` or `:req` by Ruby. Invalid
declarations raise `RSpecLean::SpecificationError` immediately.

RSpec uses `described_class` and registers one example named `proves #m` (for
instance methods) or `proves .m` (for class or module methods) at the call
site. Positional symbols such as `:focus` are tags. Every keyword declares an
input. Minitest checks the declaration when the assertion runs.

Inside the proof block, calls to the target method must match both its kind and
its parameter calling convention:

- Instance methods (`:m`) accept `subject`, `described_class.new`, or
  `Target.new` in RSpec, and `Target.new` in Minitest.
- Class and module methods (`".m"`) accept `described_class` or `Target` in
  RSpec, and `Target` in Minitest.
- Required positional parameters must be passed positionally; required keyword
  parameters must be passed as keyword arguments (in any order, including
  Ruby 3.1+ shorthand such as `value:`). Passing a Hash literal or splat for
  keyword arguments is rejected.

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

### Class methods, `module_function`, and required keyword arguments

```ruby
class LinearService
  def self.shift(base, delta:)
    base + delta
  end

  class << self
    def difference(minuend:, subtrahend:)
      minuend - subtrahend
    end
  end
end

module MathHelpers
  module_function

  def clamp_nonneg(value:)
    value < 0 ? 0 : value
  end
end
```

```ruby
# RSpec
RSpec.describe LinearService do
  prove ".shift", base: Integer, delta: Integer do |base, delta|
    expect(described_class.shift(base, delta:)).to eq(base + delta)
  end

  prove ".difference", minuend: Integer, subtrahend: Integer do |minuend, subtrahend|
    expect(described_class.difference(subtrahend:, minuend:)).to eq(minuend - subtrahend)
  end
end

RSpec.describe MathHelpers do
  prove ".clamp_nonneg", value: Integer do |value|
    expect(described_class.clamp_nonneg(value:)).to be >= 0
    expect(described_class.clamp_nonneg(value:)).to eq(value) if value >= 0
  end
end
```

```ruby
# Minitest
class LinearServiceProofTest < Minitest::Test
  def test_shift
    assert_proof LinearService, ".shift", base: Integer, delta: Integer do |base, delta|
      assert_equal(base + delta, LinearService.shift(base, delta:))
    end
  end

  def test_clamp_nonneg
    assert_proof MathHelpers, ".clamp_nonneg", value: Integer do |value|
      assert_operator(MathHelpers.clamp_nonneg(value:), :>=, 0)
      assert_equal(value, MathHelpers.clamp_nonneg(value:)) if value >= 0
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
Because the pre-proof IR search includes integer literals from the method and
conditions and Lean confirms the refutation, both the guarded return and the
equivalent conditional fail with `counterexample` (`a=1000000, b=0`).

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
`Minitest::Assertion`. Only `proved` passes. Declarations whose types are not
`Integer`, `String`, `RSpecLean::Boolean` or `[Integer]` (for example `[String]`)
are accepted but yield `unsupported` before calling the verifier.

The default verifier maps its stages to these statuses:

- Source outside the supported subset gives `unsupported` with the reason and
  its location (`file`, line and, when known, column).
- Before running a universal Lean proof, the prover evaluates the IR purely on
  small candidate inputs (integers, literals and their neighbors, strings,
  booleans, and integer arrays), skipping combinations that do not satisfy a
  precondition (`if`). When it finds a failing combination, Lean checks the
  concrete instance under the same axiom audit. Only when Lean confirms that
  the precondition holds, the claim is false, and the displayed comparison
  operands match the concrete computation does verification report
  `counterexample`, showing the argument values, left and right values of the
  failed condition, and its file and line. Both adapters show the same values:
  for `expect(x).to eq(y)` and `assert_equal(y, x)`, left is `x` and right is
  `y`. A Boolean claim such as `assert(x)` shows `right=true`. Similarly, if a
  reachable division has a zero divisor (`ZeroDivisionError`) or `clamp(a, b)`
  has `a > b` (`ArgumentError`), Lean confirms the guard (when present) and the
  violated safety condition, and verification reports `counterexample` with the
  failing arguments and the Ruby exception class. If IR evaluation
  and Lean disagree, verification reports `error` with reason
  `:counterexample_mismatch` instead of a counterexample. If Lean reaches its
  recursion, heartbeat or memory limit while checking the instance, verification gives `unproved` with Lean's error.
- When no counterexample is found and the Lean proof fails, verification gives
  `unproved` with the count of checked combinations (worded so it cannot be
  read as proved) and Lean's error.
- A missing Lean executable, a timeout (proof or startup) or a crash gives
  `error` with `reason` `:lean_unavailable`, `:timeout` or `:crashed`. A failed
  axiom audit gives `error` with `:forbidden`.

An `error` raises `RSpecLean::VerificationError`. Minitest reports it as an
error. RSpec has no separate error status for examples, so it reports a
failed example whose exception is `RSpecLean::VerificationError`.

## Supported Ruby subset

Expressions are pure. The arithmetic subset includes
Integer literals, already-loaded Integer and plain UTF-8 String constants,
`+`, `-`, `*`, `/`, `%`, `div`, `modulo`, unary `-`, comparisons, `==`, `!=`,
`&&`, `||`, `!`, local variables and assignment. Integer receivers also support
`abs`, `clamp(a, b)`, `between?(a, b)`, `zero?`, `positive?`, `negative?`,
`even?`, and `odd?`, and two-element Integer Array literals support
`[a, b].min` and `[a, b].max`.
Arrays of Integers add the operations of [Arrays of Integers](#arrays-of-integers).
Conditional expressions include the ternary form. Preconditions use
`if`/`elsif`/`else` or modifier `if`. A guarded expectation proves only the
implication from its branch condition. The absolute example says nothing
about negative inputs.

### Division, bounds checks, predicates and constants

- **Ruby floor division (`/`, `%`, `div`, `modulo`)**: Division and modulo follow
  Ruby's floor semantics (`Int.fdiv` and `Int.fmod` in Lean), matching Ruby for
  both positive and negative divisors (for example `7 / -2 == -4` and
  `7 % -2 == -1`). For every division or modulo expression, the prover
  separately proves that the divisor cannot be zero under the enclosing guards
  and branches; when a zero divisor is reachable, verification reports a
  `counterexample` with the failing inputs and `ZeroDivisionError`. For variable
  divisors, the prover adds the floor-division properties
  (`b * fdiv a b + fmod a b = a`, and `0 ≤ fmod a b < b` for `b > 0`, with the
  symmetric bounds for `b < 0`) per division expression.
- **`[a, b].min`, `[a, b].max`, `clamp(a, b)` and `between?(a, b)`**: Only
  two-element Integer Array literals (`[a, b].min` and `[a, b].max`) are
  supported here; `xs.min` and `xs.max` on a general `[Integer]` remain
  unsupported because they return `nil` on `[]`. `x.clamp(a, b)` takes two
  Integer arguments and separately proves `a <= b` under the enclosing guards
  and branches; when `a > b` is reachable, verification reports a
  `counterexample` with the failing inputs and `ArgumentError`.
  `x.between?(a, b)` returns `a <= x && x <= b` (and `false` when `a > b`,
  matching Ruby).
- **Integer predicates**: `zero?`, `positive?`, `negative?`, `even?`, and `odd?`
  accept an Integer receiver with no arguments and return a Boolean.
- **Integer and String constants**: Constant references (`LIMIT`, `Mod::LIMIT`,
  `::LIMIT`) in both the method under test and the proof block resolve only
  already-loaded constants in the enclosing lexical and ancestor scopes,
  never triggering `autoload` or `const_missing`. Qualified paths respect
  Ruby's constant visibility rules. The proof uses the values at verification
  time. Verify again after changing a constant or its contents. Only `Integer` and plain,
  valid UTF-8 `String` values (direct instances of `String` without singleton
  methods) are accepted; all other constants are `unsupported`.
  Loaded values are not redacted. The counterexample search also tries them
  as inputs, so a failure can print a constant's value in the arguments, the
  left and right values or Lean's error, and CI logs then contain it. Do not
  verify code or proofs that read a constant holding a secret, such as
  `KEY = ENV.fetch("API_KEY")`. Pass the value as a parameter instead.

### Strings, booleans and optional results

```ruby
class Tag
  def label(text, enabled)
    return nil unless enabled

    "[#{text}]"
  end
end

RSpec.describe Tag do
  prove :label, text: String, enabled: RSpecLean::Boolean do |text, enabled|
    value = subject.label(text, enabled)
    expect(value).to eq("[" + text + "]") if enabled
    expect(value).to be_nil if !enabled
  end
end

# Inside a Minitest test method
assert_proof Tag, :label, text: String, enabled: RSpecLean::Boolean do |text, enabled|
  value = Tag.new.label(text, enabled)
  assert_equal("[#{text}]", value) if enabled
  assert_nil(value) if !enabled
end
```

- `String` denotes plain, valid UTF-8 strings with standard dispatch: direct
  instances of `String` that use its standard methods. Instances of `String`
  subclasses and strings with overridden or singleton methods are out of scope,
  because they may redefine the operations Lean models. This is part of the
  contract of a proof. Verification cannot check the strings a program passes
  later, so the caller is responsible for passing plain strings.
- Use UTF-8 source for literals and interpolation. Even `"#{text}"` can return
  a different encoding in a non-UTF-8 file. Literals, `==`, `!=`,
  concatenation with `+` and interpolation of single String expressions
  preserve Unicode code point sequences. Lean uses lists of natural
  numbers, so the universal claim covers every plain string. No normalization,
  indexing, byte operations, implicit conversion of other types or ordering.
- `RSpecLean::Boolean` declares both `true` and `false`. Conditions, logical
  operands and `assert` require Boolean expressions. Ruby treats only `nil`
  and `false` as falsey. Implicit truthiness of other types (including the
  truthy empty string and zero) is outside this subset.
- A method may return a single supported type, `nil`, or one type combined
  with `nil`. Lean uses `Option` for the combination. Equality lifts a plain
  value to `some` and nil to `none`, so false and nil remain distinct.
  A guarded `return` with `if` or `unless` skips the remaining statements.
  A bare `return`, `return()` and fall-through after a final guarded return
  yield nil. A final `if` or `unless` with an `else` can return from either branch.
- RSpec `be(true)`, `be(false)`, `be(nil)` use singleton identity, equivalent
  to value equality in this domain. `be_nil` and Minitest `assert_nil` check
  exactly nil. String identity and other uses of `be(value)` are unsupported.
  Minitest 6 fails `assert_equal` whenever the expected value is nil, so an
  expected value whose type includes nil is unsupported. Use `assert_nil`.
- A pure helper that decides whether a marker equals a literal or formats a
  heading from an already classified token can be checked independently.
  Scanning lines, regex matching, loops and ActiveSupport predicates remain
  outside the subset. A helper proof cannot establish the full scanner's behavior.

**Design decision.** A guard satisfied by no input fails verification to
prevent vacuous success. Lean checks concrete witnesses separately from the
universal claims. A satisfiable guard can remain unproved when the bounded
witness search misses it.

Each expectation or assertion creates an independent proof obligation.
All must hold. A block without an expectation or assertion is rejected.

| RSpec | Minitest | Meaning |
| --- | --- | --- |
| `expect(x).to eq(y)` | `assert_equal(y, x)` | Typed value equality |
| `expect(x).to be >= y` | `assert_operator(x, :>=, y)` | Integer x is at least y |
| `expect(x).to be > y` | `assert_operator(x, :>, y)` | Integer x exceeds y |
| `expect(x).to be <= y` | `assert_operator(x, :<=, y)` | Integer x is at most y |
| `expect(x).to be < y` | `assert_operator(x, :<, y)` | Integer x is less than y |
| `expect(x).to be == y` | `assert_operator(x, :==, y)` | Typed value equality |
| `expect(p).to eq(true)` | `assert(p)` | Boolean expression p is true |

The parser rejects all other matchers, matcher blocks, assertions and calls
beyond the target method and the supported operations.
Unsupported syntax is never ignored or executed.

### Arrays of Integers

A parameter declared `[Integer]` and an Array result are Lean `List Int`. The
same expressions work in the method under test and in the proof block:

| Ruby | Meaning |
| --- | --- |
| `[1, x]`, `[]` | Array literal of Integers (no splat) |
| `xs.length`, `xs.size`, `xs.sum`, `xs.empty?`, `xs.reverse` | length, sum (0 when empty), emptiness, new reversed array |
| `xs + ys`, `xs == ys`, `xs != ys` | concatenation and Array equality |
| `xs.include?(x)`, `xs.fetch(i, default)` | membership and lookup. Negative `i` counts from the end. An index outside the array gives `default` only if it fits a signed C `long`. |
| `xs.map { \|x\| e }` | new array of the results; `e` is an Integer expression |
| `xs.select { \|x\| p }`, `xs.filter`, `xs.reject` | elements for which the Boolean `p` holds (or does not hold), order and duplicates kept |
| `xs.count { \|x\| p }`, `xs.any? { \|x\| p }`, `xs.all? { \|x\| p }` | count; `any?` is false and `all?` true for the empty array |

For `fetch`, the prover also checks that the index fits a signed C `long` on
the Ruby host. Larger or smaller Integers raise `RangeError` even on `[]`.
A guard such as `if i >= -100 && i <= 100` can establish the required bounds.

A block takes exactly one plain parameter and holds one expression, which may
read locals of the enclosing method or proof block. A block parameter shadows a
local of the same name inside the block only. Everything else about Arrays is
`unsupported`; [Arrays of Integers](collections.md) lists what is left and why.

## Trust boundary

RSpec `subject`, `described_class.new`, and Minitest `Class.new` are syntactic
receivers for a stateless instance method; RSpec `described_class` / `Target`
and Minitest `Target` are syntactic receivers for a stateless class method
(`def self.m` or `class << self`) or `module_function`. Instance and singleton
receivers are strictly separated so `#m` and `.m` cannot be confused.
Verification creates no instance. Reject custom subjects, shared context
imports, mocks, setup hooks, instance variables, dynamic dispatch, dynamic
definitions (`define_method`, `define_singleton_method`, `class_eval`,
`module_eval`, `instance_eval`) anywhere in the class or module that encloses the
target `def`, aliases, inherited or mixed-in methods (`extend` / `prepend`), and custom initialization logic on instance-method
targets. Literal `let` names unrelated to the receiver are allowed.
Verification verifies method ownership (`target` for instance methods,
`target.singleton_class` for class and module methods), checks the loaded
`InstructionSequence` against the parsed `DefNode`, and checks the owners and
native implementations of Array methods (including `min` and `max`) and
Integer, Numeric, Comparable, String, nil and Boolean operators and methods
(including `/`, `%`, `div`, `modulo`, `clamp`, `between?`, `zero?`, `positive?`,
`negative?`, `even?`, `odd?`, and inherited equality and negation). It rejects replacements.
MRI may expose a native numeric operation through a VM delegate to C. MRI
4.1 also uses such a delegate for `String#valid_encoding?`. In that version,
`TrueClass`, `FalseClass` and `NilClass` define `==` directly using the
same C function as `BasicObject#==`.
Custom input classes are outside scope.

Proofs concern the loaded method source and rely on faithful translation of
the standard Ruby semantics described above. Lean must check the prover's generated proofs offline
without `sorry` or unverified axioms. A configured verifier is trusted to
report its result honestly.

## Staged expansion plan

1. Record declarations, validate signatures and map results in both frameworks. Done.
2. Parse method and block source, reject unsupported constructs and check core methods. Done.
3. Translate obligations and guard satisfiability checks to Lean and check proofs. Done.
4. String equality, concatenation, String interpolation, Boolean inputs and
   results, optional returns and guarded returns are supported as described above.
5. Arrays of Integers: `[Integer]` parameters and results, `length`, `sum`,
   `fetch`, `map`, `select` and the other operations above. Done.
6. Division (`/`, `%`, `div`, `modulo`), two-integer `[a, b].min`/`[a, b].max`,
   `clamp(a, b)`, `between?`, integer predicates (`zero?`, `positive?`,
   `negative?`, `even?`, `odd?`), and loaded Integer/String constants. Done.
7. Extend the same natural syntax to Hash, `nil` returns of Array methods
   (`xs[i]`, `first`, `min`), sorting, Arrays of other element types, and
   broader conversions. All are outside the current subset; see
   [Arrays of Integers](collections.md) for the follow-ups.
