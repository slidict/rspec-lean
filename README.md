# rspec-lean

rspec-lean aims to let you formally verify Ruby methods with [Lean 4](https://lean-lang.org/) from [RSpec](https://rspec.info/).

**Status: early development; no features are usable yet.**

See [Calculator examples](examples/README.md) for example tests and proofs of the same Ruby class side by side.

## minitest-lean

minitest-lean aims to let you formally verify Ruby methods with Lean 4 from [Minitest](https://github.com/minitest/minitest).
It is in early development and has no usable features yet.

For the first release, run **Release** from `main` with `gem: minitest-lean`, then approve the `release` environment.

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
3. Approve the `release` environment deployment. For an unpublished version, the Release workflow ensures `v<version>` points to the release commit and publishes the gem to RubyGems.org. If publishing fails after tagging, re-run the failed release job.

## License

Released under the [MIT License](LICENSE).
