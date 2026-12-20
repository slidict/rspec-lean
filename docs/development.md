# Development guide

This document defines the prerequisites, dependency choices, architecture boundaries, and workflow for developing `rspec-lean` and `minitest-lean`.

## Lean prerequisites

- **`lean-toolchain`**: Pins the Lean 4 toolchain (`leanprover/lean4:v4.37.1`). Every checkout and CI/container build uses this file as the single source of truth.
- **elan and Lake**: Local host development requires `elan` with the toolchain version in `lean-toolchain` (which includes `lean` and `lake`), along with Ruby `>= 3.2`.
- **Running offline in the dev container**: `Dockerfile.dev` installs `elan` into `/opt/elan`, installs and selects the toolchain from `lean-toolchain` at image build time, symlinks its `bin` directory to `/opt/lean-bin`, and puts `/opt/lean-bin` at the front of `PATH`. Because `lean` and `lake` resolve directly to the installed binaries instead of `elan`'s auto-downloading shims, the container runs offline without fetching a toolchain at startup.
- **Updating the toolchain**: After changing `lean-toolchain` or `Dockerfile.dev`, recreate the container (`wip down` then `wip up -d`, or `docker compose up -d --build`) so the running environment does not keep an older toolchain.

## Runtime and development dependencies

### Runtime dependencies

- **`prism` (`>= 0.19`, `< 3`)** (both `rspec-lean.gemspec` and `minitest-lean.gemspec`): Parses Ruby method source and ASTs cleanly without evaluating target code. The `>= 0.19`, `< 3` range supports Ruby `>= 3.2`: Ruby 3.3 ships `prism` `0.19.0` as a default gem, Ruby 3.4+ ships `1.x`, and Ruby 3.2 can install `prism` from RubyGems, while `< 3` allows Prism 2.x and guards against breaking major changes. Adjust the lower bound if later implementation relies on APIs introduced after `0.19`.
- **`rspec-core` (`~> 3.0`)** (`rspec-lean.gemspec` only): Provides RSpec's runner, configuration, and example lifecycle integration without forcing `rspec-expectations` or `rspec-mocks` as runtime dependencies.
- **`minitest` (`>= 5.0, < 7`)** (`minitest-lean.gemspec` only): Provides Minitest's test base classes and runner integration. Neither gem depends on the other test framework.

### Development and test dependencies

Test gems live in `Gemfile` under `group :development, :test`. Lint and coverage gems live in the optional `tools` group, so CI and the release job do not install them. Enable it with `bundle config set --local with tools`; the dev container sets `BUNDLE_WITH=tools`.

- **`minitest` (`>= 5.0, < 7`)**: Runs the Minitest suite in `test/` via `bundle exec rake test`.
- **`rspec` (`~> 3.0`)**: Runs the RSpec suite in `spec/` via `bundle exec rspec`.
- **`rake` (`~> 13.0`)**: Provides the `spec`, `test`, and `default` tasks in `Rakefile`.
- **`rubocop` (`~> 1.0`, `tools`)**: Enforces code style and lint rules configured in `.rubocop.yml` (`TargetRubyVersion: 3.2`, `NewCops: enable`).
- **`simplecov` (`~> 0.22`, `tools`)**: Measures line coverage in `spec/spec_helper.rb` only when `ENV["COVERAGE"]` is set, keeping default test runs fast.

### Rejected dependencies and alternatives

- **A separate core gem**: Rejected because splitting shared code into a third package creates three gems to version, publish, and synchronize. Shared verification code stays in this repository and is packaged by both gems.
- **`rubocop-rspec`**: Deferred to keep the development dependency footprint and `.rubocop.yml` minimal while only core RuboCop cops are needed.
- **Property-based testing gems**: Evaluated and rejected for now. The project's goal is formal verification with Lean 4 (mathematical proofs over inputs in scope), not randomized fuzzing and shrinking. Deterministic unit specs and Minitest cases are simpler and faster for testing the Ruby parser, translator, and runner shell; property-based testing can be revisited later if randomized AST generation is needed to stress-test translation.

## Dependency direction (Functional Core / Imperative Shell)

The codebase separates pure logic from side effects with a one-way dependency flow:

```text
Adapters (rspec-lean / minitest-lean) -> Imperative Shell -> Functional Core
```

- **Functional Core**: Pure transformations (Ruby AST inspection via Prism, intermediate representations, Lean 4 source generation, Lake output parsing, diagnostic formatting). Core modules take values and return values without filesystem I/O, subprocess calls, environment access, or test-framework references.
- **Imperative Shell**: Side-effecting orchestration (reading files, managing temporary Lake workspaces, invoking `lean` and `lake`, caching results). The shell calls the core, never the reverse, and does not depend on `rspec-core` or `minitest`.
- **Adapters**: Framework-specific integration under `lib/rspec/` and `lib/minitest/`. Each adapter depends only on the shared shell/core and its own test framework.

## TDD policy

Follow Red -> Green -> Refactor for every change:

1. **Red**: Add a failing spec in `spec/` (or a Minitest test in `test/` for `minitest-lean` adapter behavior) describing the expected behavior first.
2. **Green**: Implement the minimal code needed to pass. Keep Functional Core logic testable in isolation without spawning `lean` or `lake`, and isolate subprocess or filesystem checks in shell integration tests.
3. **Refactor**: Remove duplication and keep code compliant with the cops configured in `.rubocop.yml` (`bundle exec rubocop`), `bundle exec rspec`, `bundle exec rake test`, and `gem build` for both gemspecs. Run `COVERAGE=1 bundle exec rspec` when inspecting test coverage.

## Distribution boundary and version alignment

Because a separate core gem was rejected, future shared Functional Core and Imperative Shell code in this repository will be distributed inside both `rspec-lean` and `minitest-lean`:

- **Distribution boundary**: Each gemspec's `spec.files` list must explicitly include the shared core/shell files alongside its own adapter files, while excluding the other framework's adapter (`lib/minitest/` excluded from `rspec-lean`; `lib/rspec/` excluded from `minitest-lean`). Placing shared code under a dedicated namespace outside `lib/rspec/` and `lib/minitest/` keeps packaging rules simple and prevents adapter leakage. `spec/gemspecs_spec.rb` enforces runtime dependency isolation between the two frameworks.
- **Version alignment**. Both gems and their shared code use one version, held only in `lib/rspec_lean/version.rb`. Both gemspecs read it, and each adapter's `VERSION` reads its own gem's copy of that file without loading it. When both gems are installed, Ruby loads the shared engine once, from whichever gem comes first on the load path, and each adapter rejects an engine whose version differs from its own. The bump workflow changes only that file and `Gemfile.lock` (`scripts/bump-version-files.sh`). Both gems share one release tag, `v<version>`.

## Releases

Each push to `main` refreshes the **Unreleased** draft. Release Drafter groups
merged PRs by Conventional Commit title and the `dependencies` label. Only
published `v<version>` releases, not prereleases, set the starting point for
the notes. Before the first GitHub Release, comparisons start at the previous
tag.

After the test job passes and the `release` environment is approved, the
workflow pushes the tag `v<version>`, publishes each gem that RubyGems.org does
not list yet, then publishes the notes for that tag. Both gems share the tag and
the notes. The notes compare with the previous `v<version>` tag that has a
published release, so a half-released version is skipped, and only the newest
version becomes the Latest release. The publication job refreshes the
notes even if the draft job failed or was cancelled.

While a tag has no published release, draft jobs leave the shared draft
alone. A draft job that started earlier can still turn the just-published
release back into a draft, so the publication job waits for running draft
jobs and then checks that the release is still published. If that check or
publication fails, rerun the failed jobs of the original workflow at the
tagged commit. It skips an already published gem or GitHub Release.
