# Ruby expressions in Lean

`RSpecLean.Ruby` models pure, total expressions after type and scope checking.
It assumes the standard Ruby operators without overrides. The statements
`RSpecLean::Generator::TheoremGenerator` writes against it are not what the
prover proves: the prover translates the IR itself (see [Integer proofs](prover.md)).

| Ruby | Lean evaluation |
| --- | --- |
| Integer literals, `+`, `-`, `*`, unary minus | Unbounded `Int` with `add`, `sub`, `mul`, `neg`. |
| `<`, `<=`, `>`, `>=`, `==`, `!=` | `lt`, `le`, `gt`, `ge`, `equal`, `unequal` decide integer relations and return `Bool`. |
| `Integer#abs` | `abs` negates negative inputs and preserves zero and positive inputs. |
| `!`, `&&`, `\|\|` | `logicalNot`, `logicalAnd`, `logicalOr` use Booleans only. The latter two delay the right operand until needed. |
| `if` and ternary | `choose` evaluates only the selected branch. Both branches have the same type. Nest choices for `elsif`. |
| Straight-line local assignment and use | `binding` evaluates the value and passes it to the remaining expression. A new binding can shadow an earlier one. |
| `[Integer]` values | `List Int`. `length`, `sum`, `empty?`, `reverse`, `+`, `==`, `!=` map to `arrayLength`, `arraySum`, `arrayEmpty`, `arrayReverse`, `arrayConcat`, `arrayEqual`, `arrayUnequal`. |
| `include?`, `fetch(i, d)` | `arrayInclude`, `arrayFetch`. For indexes that fit a signed C `long`, a negative index counts from the end and an index outside the array gives the default. The prover checks these bounds separately. |
| `map`, `select`, `reject`, `count`, `any?`, `all?` with a block | `arrayMap`, `arraySelect`, `arrayReject`, `arrayCount`, `arrayAny`, `arrayAll`. The block is a function of its one parameter. |

[Arrays of Integers](design/collections.md) gives the full table and what is not covered.

Only straight-line assignments map to `binding`. In Ruby a branch can
update a local that is read later. The front end must either reject the
assignment or rewrite it as a straight-line binding of a conditional value.
When both paths assign the local, the conditional selects between their
values. A skipped assignment preserves the earlier value `b0`, as in
`b = if c then x else b0 end`. The front end rejects a read if any path
leaves the local unassigned.

For each assertion, prove `guarded condition claim` for every input.
The claim must be true whenever the branch condition holds. Use true
for unconditional claims. Separately prove `reachable` for the branch
condition over inputs so an impossible guard cannot pass verification.

`distance_eq_abs` proves that Calculator's `if a >= b then a - b else b - a end`
equals `(a - b).abs` for all integers.
`distance_comm` and `distance_nonneg` prove symmetry and non-negativity
of `(a - b).abs` for all integers. Division (`/`), remainder (`%`), general
Ruby truthiness, side effects and exceptions are outside this model.

With the pinned toolchain installed, run `lake build --wfail` for the proofs and
examples. Run `bundle exec rspec --tag lean`
for the source checks and offline Ruby comparison. The source checks
reject options that skip kernel checking in Lean files and `lakefile.toml`,
and flag metaprogramming in the semantics library. With Lean they check
that every declaration under `lean/RSpecLean/Ruby/` or in `lean/RubyTests.lean`
uses no axiom other than `propext`, `Classical.choice` and `Quot.sound`
(the check `#print axioms` performs). The Lean specs skip when `lean` or
`lake` is absent from PATH, and fail instead when `RSPEC_LEAN_REQUIRE_LEAN=1`
is set. CI sets it in the `lean` job, which runs the full `bundle exec rspec`
and `bundle exec rake test` suites (and the two proof examples) with the pinned
toolchain on PATH, so an untagged example that proves with Lean cannot be
skipped; the `test` job has no Lean, so the Lean specs skip there. Finite agreement provides evidence only. It
cannot prove that translating Ruby programs preserves their meaning.
