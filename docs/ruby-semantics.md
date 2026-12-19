# Ruby expressions in Lean

`RSpecLean.Ruby` models pure, total expressions after type and scope checking.
It assumes the standard Ruby operators without overrides.

| Ruby | Lean evaluation |
| --- | --- |
| Integer literals, `+`, `-`, `*`, unary minus | Unbounded `Int` with `add`, `sub`, `mul`, `neg`. |
| `<`, `<=`, `>`, `>=`, `==`, `!=` | `lt`, `le`, `gt`, `ge`, `equal`, `unequal` decide integer relations and return `Bool`. |
| `Integer#abs` | `abs` negates negative inputs and preserves zero and positive inputs. |
| `!`, `&&`, `\|\|` | `logicalNot`, `logicalAnd`, `logicalOr` use Booleans only. The latter two delay the right operand until needed. |
| `if` and ternary | `choose` evaluates only the selected branch. Both branches have the same type. Nest choices for `elsif`. |
| Straight-line local assignment and use | `binding` evaluates the value and passes it to the remaining expression. A new binding can shadow an earlier one. |

Only straight-line assignments, outside any `if`, ternary, `&&` or `||`
operand, map to `binding`. In Ruby an assignment inside a branch stays
visible after the branch: with `a = 5`,
`b = 0; if a > 0 then b = a else b = 1 end; b` returns 5, while a binding
scoped to the branch would leave `b` as 0. Assignments inside a branch,
and any reassignment whose value would escape a branch, are outside the
supported subset, and the front end must reject them.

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
is set, as in CI. Finite agreement provides evidence only. It
cannot prove that translating Ruby programs preserves their meaning.
