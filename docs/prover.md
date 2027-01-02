# Lean proofs

Pass an IR theorem to `RSpecLean::Prover::Runner.new.run(theorem)`.
Use an installed Lean 4 executable on PATH or set `lean:` to its binary.
Relative paths resolve when the runner is constructed.

Proofs run on the toolchain in the gem's `lean-toolchain` file. Resolution order:

1. An explicit `lean:` path (containing `/` or `\`) is never auto-downloaded.
   When it points to an elan proxy, the runner starts the pinned toolchain's
   own binary from that elan home (or reports `lean_unavailable` if that
   toolchain is missing); any other explicit binary runs as given.
2. With the default `lean` command, an executable on `PATH` is used first.
   When it is an elan proxy, the runner uses that elan home's pinned toolchain
   binary instead of the proxy so elan never selects another directory's
   toolchain or downloads implicitly.
3. When `lean` is not found on `PATH` (or an elan proxy on `PATH` lacks the
   pinned toolchain), the runner checks its verified user cache directory
   (`RSPEC_LEAN_CACHE_DIR`, or the OS cache directory under `rspec-lean`) for
   a cached toolchain whose `.rspec-lean-sha256` marker matches the gem's
   pinned SHA-256 digest. On every lookup it also rebuilds the per-file
   records of the files a proof run can load (`RuntimeManifest`: the lean
   executable, shared libraries and `Init` prelude modules by content, and
   every file name in `bin`, `lib` and `lib/lean`, where the dynamic loader
   searches) and compares their digest with the one pinned in the gem for the
   platform. A cache that fails this check is downloaded again, or reported as
   `lean_unavailable` with the changed file when downloading is disabled.
   The records written at install time (`.rspec-lean-files`) only name the
   changed file; trust comes from the pinned digest. A file replaced between
   the check and the start of Lean is not detected, so a shared cache must
   still be writable only by trusted users.
4. If not yet cached and auto-download is enabled (default unless
   `RSPEC_LEAN_OFFLINE=1` or `auto_download: false`), the runner downloads the
   official Lean 4 `.zip` release over HTTPS, verifies its SHA-256 digest
   against the checksum pinned in the gem, extracts it into a staging directory
   using Ruby's standard `zlib`, and atomically moves it into the cache.
   Archives whose SHA-256 does not match are discarded immediately and never
   extracted or cached, and an extracted tree whose runtime records do not
   match the pinned digest is not cached either.

`timeout` limits each Lean proof run only (default 10 seconds).
`startup_timeout` (default 60 seconds, or `config.timeout` when that is longer) separately limits Lean's first startup
warm-up per resolved Lean binary in a Ruby process: before the first proof run,
the runner compiles a trivial `Warmup.lean` module under `startup_timeout` so
cold startup overhead (such as initial OS or antivirus scanning on Windows) is
not charged against `timeout`. Concurrent runners share the startup for the
same binary. A failed startup stops that run and the next run retries it.
`download_timeout` (default `nil`, no
overall limit) separately limits a first-time install: waiting for another
process that is installing into the same cache, the download and the
extraction. A download that runs out of time is removed and reported as
`lean_unavailable`.

For offline CI, pre-warm the cache with `RSpecLean.install_lean!` (using
`RSPEC_LEAN_CACHE_DIR` or `config.cache_dir`) and run tests with
`RSPEC_LEAN_OFFLINE=1` (or pass an explicit `lean:` path).

The work directory also gets the pinned `lean-toolchain` file, and the child
gets `ELAN_TOOLCHAIN` set to it.

The strategy encodes symbols, represents Boolean values as `Bool`, and
casts `Int.natAbs` to an integer for absolute value. It models UTF-8 strings
as lists of natural numbers holding code points and optional results as
`Option`. Comparisons use `decide`. The proof tactics include `simp only
[subject]`, `split`, `simp_all`, `omega`, `decide` and `grind`.

Guard existence is checked separately. Integer witnesses start with 0, 1
and −1. The strategy adds other integer literals from the guard, then their
neighbors, up to nine distinct candidates in total. Boolean witnesses are
false and true. For strings the strategy
uses the empty string and up to 20 distinct nonempty literals from the
guard, the proof's local assignments and the target method, in that order.
It adds at least one short string that equals none of them.
It tries every combination of these candidates if there are at most 64.
Otherwise it first tries every combination that uses only 0, 1 and −1 for
integers, if there are at most 64 of those. Then it groups the remaining
strings and integers into pairs, keeping the empty string and zero in
every group. For up to three parameters it tries all combinations within
each choice of groups. For longer signatures it tries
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

Only `proved` passes. Every claim, guard, and counterexample confirmation proof
needs a successful Lean run and an axiom report limited to `propext`,
`Classical.choice` and `Quot.sound`.
Forbidden constructs, warnings about admitted proofs or failed audits give
`forbidden`. Unsupported parameter or return types (anything but Integer, String, Boolean and
Integer arrays) give `unsupported` before Lean starts.

Before running a universal proof, the runner performs a bounded, pure IR search
(`RSpecLean::Counterexample::Search` using `RSpecLean::IR::Evaluator`) without
calling user Ruby methods or instantiating target classes. Candidate values
cover small integers (`0`, `1`, `-1`, `2`, `-2`, and more) together with
integer literals from the conditions and then the method, plus their neighbors
(`n - 1`, `n + 1`), booleans, UTF-8 strings (empty, literals, and fresh strings), and
integer arrays (empty, small, duplicate, order-sensitive, and extracted
literals). Combinations that fail every obligation's guard (`if`) are not
counted. The search stops after 500 checked combinations, 2,000 attempts,
or 0.5 seconds by default. It checks the deadline while collecting literals
and evaluating expressions, including inside nested iterations. An incomplete
evaluation does not count. To bound repeated squaring and concatenation, the
search skips inputs that produce values over 65,536 bits for an integer,
bytes for a string, or elements for an array. It also skips a failing input when
the integers in an array to be reported exceed 65,536 bits in total, because the
Lean source and the failure message write out every element. These limits apply
only to the search. Lean still checks the universal claim if the search finds no candidate.

When the search finds a failing combination, the runner builds a concrete Lean
module binding the parameters to those exact values and runs Lean to prove that
the guard holds (when present) and the claim evaluates to `false`. For a
comparison, Lean also checks each operand against the value to display.
If evaluation raises on a zero divisor or inverted clamp bounds, Lean checks
the violated safety condition instead. The search evaluates assignments,
conditions and assertions in source order so that an earlier exception takes
precedence. Only when Lean proves and audits the concrete module does the
runner report `counterexample`, with the inputs, location and either the
comparison values and operator or the Ruby exception class.
If Lean reaches its recursion, heartbeat or memory limit
inside the confirmation proof, for example on a list of several thousand elements, the
runner reports `not_proved` with Lean's error and no count of checked
combinations. If Lean fails there for any other reason, the IR
evaluator and Lean disagreed; the runner reports `disagreement` (mapped by
`Verifier` to `error` with reason `:counterexample_mismatch`), never a
counterexample.

When no counterexample is found, the runner runs the universal proof. Errors
located inside a generated proof, from its `by` to its axiom report, give
`not_proved` together with the number of precondition-satisfying combinations
checked, which `Verifier` formats as `unproved` while making clear the property
was not proved. Missing or non-executable binaries give `lean_unavailable`.
Other spawn failures, signals, unexpected exits and exit 1 with any error
outside the generated proofs, such as a failed import at `Proof.lean:1:0`,
give `crashed`. Output over 1 MiB on either stream is cut there and gives
`crashed` unless the proof succeeded. Exceeding either `startup_timeout` during
warm-up or `timeout` during a proof gives `timeout`. Results retain process
status and both output streams.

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
