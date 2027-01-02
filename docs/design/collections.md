# Arrays of Integers

Pure Ruby code that works on collections is the next step after Integer
arithmetic. This page records what the first stage covers, how each operation
maps to Lean, what Ruby behavior it keeps, and what is left with the reason.

## What real code needs

The work started from three non-public application services, which this
repository does not copy. Together they need:

| Need | Operations |
| --- | --- |
| Normalize heading levels | arrays of numbers, a Hash of counts, `each`, `min` |
| Insert page markers | arrays, `sort_by`, `filter_map`, `each_line` (a String method) |
| Compare two settings records | Hash lookup, set difference of Hash keys |

Most of that is not yet provable. The stage below takes the part that is pure,
total in Ruby, and can be proved without changing the type system more than
needed: arrays whose elements are Integers, and the operations that build a new
array or an Integer from one.

## Declaring array types

```ruby
prove :double_all, xs: [Integer] do |xs|
  expect(subject.double_all(xs).sum).to eq(xs.sum * 2)
end

assert_proof Stats, :double_all, xs: [Integer] do |xs|
  assert_equal(xs.sum * 2, Stats.new.double_all(xs).sum)
end
```

`[Integer]` is a one-element array holding the element class. It is the
natural way to write "an Array of Integers" in a keyword list, and a
declaration for any other element type, such as `[String]`, is `unsupported`.

## Correspondence table

Every row has a Lean model in `lean/RSpecLean/Ruby/Semantics.lean` (checked
against Ruby by `spec/ruby_semantics_spec.rb`), a proof text in
`RSpecLean::Prover::Strategy`, and examples in `spec/rspec_lean/array_proof_spec.rb`.

| Ruby | Lean text the prover proves | Ruby behavior kept |
| --- | --- | --- |
| `[a, b]`, `[]` | `[a, b]`, `[]` | Empty literal is an empty array. |
| `xs.length`, `xs.size` | `Int.ofNat (List.length xs)` | `0` for `[]`. |
| `xs.sum` | `List.sum xs` | `0` for `[]`; Integers do not overflow. |
| `xs.empty?` | `xs = []` | |
| `xs.reverse` | `List.reverse xs` | New array; `xs` is unchanged. |
| `xs + ys` | `xs ++ ys` | Order kept, duplicates kept. |
| `xs == ys`, `xs != ys` | `=`, `≠` | Same length, same elements in the same order. |
| `xs.include?(x)` | `x ∈ xs` | `false` for `[]`. |
| `xs.fetch(i, d)` | `rubyFetch xs i d` | `i < 0` counts from the end (`-1` is last); an index within signed C `long` bounds but outside the array gives `d`, also for `[]`. |
| `xs.map { \|x\| e }` | `List.map (fun x => e) xs` | Order and duplicates kept. |
| `xs.select`, `filter` | `List.filter (fun x => decide p) xs` | Order and duplicates kept. |
| `xs.reject { \|x\| p }` | `List.filter (fun x => !decide p) xs` | |
| `xs.count { \|x\| p }` | `List.countP` | Counts duplicates separately. |
| `xs.any? { \|x\| p }` | `∃ x, x ∈ xs ∧ p` | `false` for `[]`. |
| `xs.all? { \|x\| p }` | `∀ x, x ∈ xs → p` | `true` for `[]`. |

## Choices that keep the translation faithful

- Only operations that build a new value are accepted. `map!`, `each`, `<<`,
  and any other destructive or effectful method are `unsupported`, so a proof
  never has to model mutation.
- The block of an iteration has one plain parameter and one expression. It can
  read variables of the enclosing method, but it cannot assign to them.
- Operations whose Ruby result can be `nil` are left out (`xs[i]`, `first`,
  `last`, `min`, `max`, `find`). `fetch` with a default covers indexing
  without introducing `nil`. Two-element Array literals of Integers support `[a, b].min`
  and `[a, b].max` because the array is always nonempty.
- Ruby raises `RangeError` before lookup when a `fetch` index does not fit a
  signed C `long`. The prover requires a separate proof of the bounds at each
  use, including calls inside guards and blocks. Every `if` and `elsif`
  condition is checked under the conditions that lead to it, even when its
  branch asserts nothing. For example, on an empty
  array the default is guaranteed for `-100 <= i && i <= 100`. The same claim
  for every Integer is invalid. The prover checks every element of an
  iteration, so it may reject safe code that relies on early termination.
  It checks conditional assignments under the guards that lead to them.
- Other operations that raise for some arguments are left out (`first(-1)`,
  `take(-1)`), because the model is total.
- The verifier checks that `Array` methods used here, and Integer's, still have
  their core definitions, like it does for Integer operators.

## Boundaries that are proved, not sampled

`spec/rspec_lean/array_proof_spec.rb` proves claims over every array for empty
arrays, indexes at, past and before both ends, repeated elements, and
concatenation order. For each family it also checks that a wrong claim does not
prove, for example `xs.reverse == xs`, `concat` commuting, a count that ignores
duplicates, and a guard that no array satisfies. The same claims run through
RSpec and Minitest in `spec/integration_spec.rb`.

A second check is evidence only: the same spec compares the Lean text with
Ruby's own result on concrete arrays, so a translation mistake in a rarely
reached case (an empty array, `fetch(-4)` on three elements) shows up there.

## What the prover can and cannot do

It tries `omega`, `simp` and induction on each array parameter. Claims that are
linear in lengths and sums, and structural claims such as idempotence of a
filter, prove. Some valid claims stay `unproved`:

- Products of two unknowns, such as `xs.sum + k * xs.length` (`omega` is linear).
- Indexing into a concatenation with a computed position, such as
  `fetch(xs + [7], -1)`.
- A guard that calls the target itself and returns a Boolean (`if subject.any?(xs)`),
  because the witness search evaluates guards with `decide`.

`unproved` never means false; only `counterexample` (a refuted closed
proposition) does.

## Left for later

Each item needs a type system or semantic extension of its own, so they are
separate follow-ups rather than part of this stage.

| Gap | Why it is not in this stage |
| --- | --- |
| Hash | Needs key types (Symbol, String, Integer), `nil` for a missing key, insertion order, and a unique-key invariant for Lean's association list. Probably `{Integer => Integer}` first, then Symbol keys. |
| `nil` results: `xs[i]`, `first`, `last`, `min`, `max`, `find` | Optional results and `nil` claims exist for Integer, String and Boolean values. These methods still need translations that return an optional Integer. |
| `sort`, `sort_by`, `uniq`, `min_by` | Needs order and stability lemmas. `uniq` keeps the first occurrence, which `List.eraseDups` also does. |
| `filter_map`, `flat_map`, `each_with_index`, `zip`, `take`, `drop`, `first(n)`, `inject`, `sum { }` | Block forms with more than one result type, indexes, or partial arguments. |
| Arrays of other elements: String, nested arrays, Hash | Needs a general element type. |
| `each` for effects and `<<`, `push` | Destructive. Out of scope by design; rewrite the method to build a new array. |
| String methods such as `each_line` | The String stage of the [staged expansion plan](api.md#staged-expansion-plan). |
| Nonlinear arithmetic in claims | Needs a stronger arithmetic tactic than `omega`. |
