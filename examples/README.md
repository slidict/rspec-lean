# Calculator: example tests and proofs

These files test one Ruby class, [`Calculator`](calculator.rb), in two ways:

| File | What it does |
| --- | --- |
| [`spec/calculator_spec.rb`](spec/calculator_spec.rb) | 40 ordinary RSpec examples. |
| [`test/calculator_test.rb`](test/calculator_test.rb) | The same 40 inputs and expectations as Minitest assertions. |
| [`spec/calculator_proof_spec.rb`](spec/calculator_proof_spec.rb) | rspec-lean: 5 methods, 8 properties, proved for all integers. |
| [`test/calculator_proof_test.rb`](test/calculator_proof_test.rb) | minitest-lean: the same 5 methods and 8 properties. |
| [`calculations.rb`](calculations.rb) | 10 common application calculations (pagination, bill splitting, discount, clamping, time rounding, retry delay, stock deduction, even alignment, balance labels, and 24-hour wrap-around). |
| [`spec/calculations_proof_spec.rb`](spec/calculations_proof_spec.rb) | rspec-lean proofs for all 10 calculations using division, modulo, `min`/`max`, `clamp`, `between?`, integer predicates, and constants. |
| [`test/calculations_proof_test.rb`](test/calculations_proof_test.rb) | minitest-lean proofs for the same 10 calculations. |

## Running them

From the repository root:

```sh
bundle exec rspec examples/spec/calculator_spec.rb
bundle exec ruby -Ilib examples/test/calculator_test.rb
bundle exec rspec examples/spec/calculator_proof_spec.rb
bundle exec ruby -Ilib examples/test/calculator_proof_test.rb
bundle exec rspec examples/spec/calculations_proof_spec.rb
bundle exec ruby -Ilib examples/test/calculations_proof_test.rb
```

The first two are ordinary tests and need only Ruby. The proof files run the
RSpec and Minitest adapters with Lean: the adapters are integrated, so each
property is proved for real and the run needs the pinned Lean toolchain on
PATH. The `lean` job in CI runs both proof files. `bundle exec rspec` and
`bundle exec rake test` do not.

## One property instead of 16 cases

The example tests check `distance` on 16 representative cases, every pair
with `a` and `b` in {-10, -1, 0, 10}:

| `a` \ `b` | -10 | -1 | 0 | 10 |
| --- | --- | --- | --- | --- |
| **-10** | 0 | 9 | 10 | 20 |
| **-1** | 9 | 0 | 1 | 11 |
| **0** | 10 | 1 | 0 | 10 |
| **10** | 20 | 11 | 10 | 0 |

The proof states one property instead:

```ruby
prove :distance, a: Integer, b: Integer do |a, b|
  expect(subject.distance(a, b)).to eq((a - b).abs)
end
```

Example tests check the finite inputs they list. A bug that shows only on
other inputs passes them. The proof covers every declared input, here every
pair of integers, under the documented Ruby semantics and translation
assumptions (see the [Public API design](../docs/design/api.md)).

Ordinary RSpec can also be parameterised, for example by looping over the
16 pairs, to shorten the code. The point is the coverage, not the line count:
a shorter example test still checks only the inputs it lists.

## Using it in your project

RSpec users add rspec-lean to the Gemfile:

```ruby
gem "rspec-lean"
```

Minitest users add minitest-lean:

```ruby
gem "minitest-lean"
```
