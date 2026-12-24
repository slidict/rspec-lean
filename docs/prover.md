# Lean proofs

Pass an IR theorem to `RSpecLean::Prover::Runner.new.run(theorem)`.
Use an installed Lean 4 executable on PATH or set `lean:` to its binary.
Relative paths resolve when the runner is constructed.

Proofs run on the toolchain in the gem's `lean-toolchain` file. When `lean`
is an elan proxy, the runner starts that toolchain's own binary from the elan
home instead of the proxy, so no toolchain is chosen from the directory or its
parents and nothing is downloaded. If the toolchain is not installed, the
result is `lean_unavailable`; install it with `elan toolchain install`. The
work directory also gets that `lean-toolchain` file, and the child gets
`ELAN_TOOLCHAIN` set to it. Any other binary runs as given.

The strategy encodes symbols, represents Boolean values as `Bool`, and
casts `Int.natAbs` to an integer for absolute value. It models UTF-8 strings
as lists of natural numbers holding code points and optional results as
`Option`. Comparisons use `decide`. The proof tactics include `simp only
[subject]`, `split`, `simp_all`, `omega`, `decide` and `grind`.

Guard existence is checked separately. Integer witnesses come from 0, 1
and −1. Boolean witnesses are false and true. For strings the strategy
uses the empty string and up to 20 distinct nonempty literals from the
guard, the proof's local assignments and the target method, in that order.
It adds at least one short string that equals none of them.
It tries every combination of these candidates if there are at most 64.
Otherwise it takes the string literals two at a time. For each pair it tries
every combination for up to three parameters. For longer signatures it tries
three uniform assignments of candidate indexes and up to 24 mixed
assignments, which cover only some combinations. Each claim still
quantifies over all declared inputs; for `String` these are
[plain strings](design/api.md#strings-booleans-and-optional-results).

Arrays of Integers are `List Int`. A goal over an array adds `simp` and
`induction` on each array parameter to the tactics above, and the source
defines Ruby's `fetch` when the theorem uses it. For each use of `fetch`,
the strategy generates an additional proof that the index fits the host's
signed C `long`, including indexes in the target at its actual arguments.
These proofs require the same axiom audit as claims. Each alternative must close
the goal, so a false claim still fails inside its generated proof. Guard
witnesses for an array parameter come from three arrays (empty, one element,
three elements with a zero), paired with 0, 1 and −1 the same way. See
[Arrays of Integers](design/collections.md).

The runner receives the IR theorem and builds its Lean source through this
strategy. It does not use the statements over `RSpecLean.Ruby` that
`RSpecLean::Generator::TheoremGenerator` produces; the verifier generates them
only to reject a declaration that cannot be expressed.

Other witnesses and nonlinear arithmetic may leave valid claims unproved.

Only `proved` passes. Every claim and guard proof needs a successful Lean run
and an axiom report limited to `propext`, `Classical.choice` and `Quot.sound`.
Forbidden constructs, warnings about admitted proofs or failed audits give
`forbidden`. Unsupported parameter or return types (anything but Integer, Boolean and
Integer arrays) give `unsupported` before Lean starts.
Errors located inside a generated proof, from its `by` to its axiom report,
give `not_proved` unless Ruby independently finds
a false unguarded literal comparison with no parameters (`counterexample`,
empty assignment). Missing or non-executable binaries give `lean_unavailable`.
Other spawn failures, signals, unexpected exits and exit 1 with any error
outside the generated proofs, such as a failed import at `Proof.lean:1:0`,
give `crashed`. Output over 1 MiB on either stream is cut there and gives
`crashed` unless the proof succeeded. Exceeding the deadline gives `timeout`. Results retain process status and
both output streams.

Each run uses one Lean worker in a disposable private directory. The wall
limit defaults to 10 seconds (`timeout:`). Expiry kills the process group,
or on Windows the whole process tree with `taskkill /T /F`, so the real Lean
under a launcher stops too. A child that exits just before the kill keeps its
real result; on Windows, where the status cannot tell, a successful kill
counts as `timeout`. An exception while waiting, such as Interrupt, also
kills and reaps the child before it propagates. A temporary directory that
cannot be removed gives a warning and never replaces the result or the
exception.
Where supported, CPU time is capped at the rounded-up deadline plus one
second, address space at 8 GiB and file size at just over 1 MiB. Lower hard limits take precedence.
