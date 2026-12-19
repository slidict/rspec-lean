# Integer proofs

Pass an IR theorem to `RSpecLean::Prover::Runner.new.run(theorem)`.
Use an installed Lean 4 executable on PATH or set `lean:` to its binary.
Relative paths resolve when the runner is constructed.
Use the binary directly to avoid toolchain managers that install missing versions.

The strategy encodes symbols, translates booleans to propositions and represents
absolute value by casting `Int.natAbs` to an integer. It uses only
`try`, `simp only [subject]`, `repeat'`, `split`, `first`, `omega`, `decide`,
`repeat` and `refine`. Guard existence is checked separately with uniform
integer witnesses 0, 1 and −1. Other witnesses and nonlinear arithmetic may
leave valid claims unproved.

Only `proved` passes. Every claim and guard proof needs a successful Lean run
and an axiom report limited to `propext`, `Classical.choice` and `Quot.sound`.
Forbidden constructs, warnings about admitted proofs or failed audits give
`forbidden`. Unsupported parameter or return types give `unsupported` before Lean starts.
Errors located in `Proof.lean` give `not_proved` unless Ruby independently finds
a false unguarded literal comparison with no parameters (`counterexample`,
empty assignment). Missing or non-executable binaries give `lean_unavailable`.
Other spawn failures, signals, unexpected exits and exit 1 without a located
proof error give `crashed`. Exceeding the deadline gives `timeout`. Results retain process status and
both output streams.

Each run uses one Lean worker in a disposable private directory. The wall
limit defaults to 10 seconds (`timeout:`). Expiry kills the child on Windows
and the process group elsewhere.
Where supported, CPU time is capped at the rounded-up deadline plus one
second and address space at 8 GiB. Lower hard limits take precedence.
