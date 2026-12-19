# rspec-lean

This repository builds two gems that formally verify Ruby methods with
[Lean 4](https://lean-lang.org/):

| Gem | Framework | Entry point | Runtime dependencies |
|---|---|---|---|
| `rspec-lean` | [RSpec](https://rspec.info/) | `require "rspec/lean"` | `rspec-core`, `prism` |
| `minitest-lean` | [Minitest](https://github.com/minitest/minitest) | `require "minitest/lean"` | `minitest`, `prism` |

Each gem ships the shared engine (`rspec_lean`) and only its own adapter, so
neither installs the other framework. Both are released together at one
version. Install the one for your test framework, or both:

```ruby
# Gemfile
group :test do
  gem "rspec-lean"    # RSpec
  gem "minitest-lean" # Minitest
end
```

Both need a Lean 4 toolchain: the one in [`lean-toolchain`](lean-toolchain),
installed with elan. Having both gems in one bundle (or installed side by side)
needs the same version of each, even if you load only one adapter: Ruby loads
the shared engine once, from whichever gem comes first on the load path, and an
adapter whose version differs raises `RSpecLean::Error` when it loads.

**Status: early development.** The engine proves integer methods in a small
Ruby subset (see [Public API design](docs/design/api.md)). RubyGems.org
lists rspec-lean 0.0.1 and minitest-lean 0.0.1, placeholder releases from
before the engine; no release with the engine is out yet, and the API may
still change.

See [Calculator examples](examples/README.md) for example tests and proofs of the same Ruby class side by side.

## Development

See [Development guide](docs/development.md) for Lean prerequisites, dependencies, architecture, and workflow.
See [Public API design](docs/design/api.md) for the shared DSL, verification statuses, supported Ruby subset, and trust boundary.

```sh
bundle install
bundle exec rake
```

## Development environment

Run these commands from the repository root. The container runs Lean and Lake
directly from the installed toolchain so they do not download a compiler at startup.

- After changing `lean-toolchain` or `Dockerfile.dev`, recreate the container:
  `wip down` then `wip up -d`, or `docker compose up -d --build`. A running
  container keeps the old toolchain.
- Wip names the container after the service, so every checkout of this repository
  shares it. Run `wip down` before working in another checkout.

### Windows with [Wip](https://github.com/slidict/wip) and Docker Compose

```powershell
wip up -d
wip bundle install
wip rspec
wip rake test
wip lean --version
wip down
```

### Linux and macOS with Docker Compose

```sh
docker compose build
docker compose up -d
docker compose exec rspec-lean bundle install
docker compose exec rspec-lean bundle exec rspec
docker compose exec rspec-lean bundle exec rake test
docker compose exec rspec-lean lean --version
docker compose down
```

## Releasing

1. Run **Bump Version** from `main` in the Actions tab. `auto` picks the level from commits since the current version's tag. If that tag is missing, release the pending version first or choose a manual level. If the bump branch already exists, use the existing branch.
2. CI does not start automatically on the pull request it opens. Close and reopen it to start CI, then review and merge it.
3. Approve the `release` environment deployment. For an unpublished version, the Release workflow first runs a read-only test job that installs the Lean toolchain pinned in `lean-toolchain` and runs both gems' full test suites with Lean (`RSPEC_LEAN_REQUIRE_LEAN=1`, so a missing Lean fails instead of skipping). Only after that passes does the release job, from its own checkout of the same commit and without Lean, build both gems, ensure `v<version>` points to the release commit and publish each gem that RubyGems.org does not list yet. If one gem fails after the other was published, re-run the failed release job while GitHub still allows a re-run of that run: it keeps the tag and publishes only the missing gem. Until then, the Release workflow fails on every later push to `main`. If the run can no longer be re-run, recover with a version bump: run **Bump Version** with a manual level. The gem that failed then skips the version that was only partly released.

After the gems are published, the same workflow publishes the GitHub Release notes for `v<version>`; see [Releases](docs/development.md#releases).

Releases run only through that workflow; `rake rspec_lean:release` and `rake minitest_lean:release` refuse. `rake build` builds both gems into `pkg/`. To check built gems in a clean environment, see [Installing the built gems](docs/installing-built-gems.md).

## License

Released under the [MIT License](LICENSE).
