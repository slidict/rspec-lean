# rspec-lean

This repository builds two gems that formally verify Ruby methods with
[Lean 4](https://lean-lang.org/):

| Gem | Framework | Entry point | Runtime dependencies |
|---|---|---|---|
| `rspec-lean` | [RSpec](https://rspec.info/) | `require "rspec/lean"` | `rspec-core`, `prism` |
| `minitest-lean` | [Minitest](https://github.com/minitest/minitest) | `require "minitest/lean"` | `minitest`, `prism` |

**Slides:** [16 passing tests, one hidden bug](https://slidict.io/slides/268)

Each gem ships the shared engine (`rspec_lean`) and only its own adapter, so
neither installs the other framework. Both are released together at one
version. Add the one for your test framework to your Gemfile, or both.
The engine ships in both gems from the first release after the placeholder
0.0.1; check the versions with `gem list --remote --all rspec-lean` (or
`minitest-lean`).

Both run proofs with the Lean 4 toolchain pinned in [`lean-toolchain`](lean-toolchain).
If `lean` is already on `PATH` (including an elan installation that has the pinned
toolchain) or configured via `RSpecLean.configure { |c| c.lean = ... }`, that
executable is used as before. Otherwise, the gem automatically downloads the
official Lean 4 release archive for the host platform, verifies its SHA-256
digest against the checksum pinned in the gem, and caches it under the user's
cache directory (`$XDG_CACHE_HOME/rspec-lean` or `~/.cache/rspec-lean` on Linux,
`~/Library/Caches/rspec-lean` on macOS, `%LOCALAPPDATA%\rspec-lean` on Windows,
overridable with `RSPEC_LEAN_CACHE_DIR` or `config.cache_dir`).

`config.timeout` limits each Lean run only. The first-time download is limited
separately by `config.download_timeout` (seconds; `nil`, the default, sets no
overall limit, though each connection still times out when idle). When the
download does not finish in time, the specification reports `lean_unavailable`.

Each time a cached toolchain is used, rspec-lean hashes the Lean executable,
its shared libraries and the prelude modules again and compares them, together
with the names of the files in the directories the dynamic loader searches,
with a digest pinned in the gem. A cache whose files were changed is downloaded
again, or reported as `lean_unavailable` when downloading is disabled. This
adds roughly one second per Lean run. The check cannot stop a file being
replaced between the check and the start of Lean, so a shared cache should
still be writable only by trusted users.

For offline CI environments without network access during test runs, pre-fetch
the toolchain into a cached directory or point to an installed binary:

```sh
# Pre-populate the cache during image build or a networked setup step
# (RSpecLean.install_lean!(download_timeout: 600) limits the download):
RSPEC_LEAN_CACHE_DIR=/opt/rspec-lean-cache bundle exec ruby -rrspec_lean -e 'puts RSpecLean.install_lean!'

# Run tests offline against the pre-populated cache:
RSPEC_LEAN_OFFLINE=1 RSPEC_LEAN_CACHE_DIR=/opt/rspec-lean-cache bundle exec rspec
```

Having both gems in one bundle (or installed side by side)
needs the same version of each, even if you load only one adapter: Ruby loads
the shared engine once, from whichever gem comes first on the load path, and an
adapter whose version differs raises `RSpecLean::Error` when it loads.

**Status: early development.** The engine proves methods over integers,
UTF-8 strings, booleans and arrays of integers, including guarded returns and
optional results. See the [supported Ruby subset](docs/design/api.md#supported-ruby-subset)
and [Arrays of Integers](docs/design/collections.md). The API may still change.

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
3. Wait for the test job, then approve the `release` environment deployment. The test job runs first, with the pinned Lean, as CI's `lean` job does. After the approval, one job:
   - rechecks what is unpublished and fails if `v<version>` is now on another commit;
   - builds both gems and points `v<version>` at the release commit;
   - publishes each gem that RubyGems.org does not list yet.

If one gem fails after the other was published:

- Re-run the failed release job while GitHub allows it. It keeps the tag and publishes only the missing gem.
- Until then, later pushes to `main` release nothing and leave a warning and a "Release blocked" note in the run summary.
- If the run can no longer be re-run, run **Bump Version** with a manual level. The gem that failed then skips the partly released version. Its tag has no GitHub Release, and the next release's notes skip it, so its changes appear under the next notes.

After the gems are published, the same workflow publishes the GitHub Release notes for `v<version>`; see [Releases](docs/development.md#releases).

Releases run only through that workflow; `rake rspec_lean:release` and `rake minitest_lean:release` refuse. `rake build` builds both gems into `pkg/`. To check built gems in a clean environment, see [Checking the built gems](docs/installing-built-gems.md).

## License

Released under the [MIT License](LICENSE).
