# rspec-lean

rspec-lean aims to let you formally verify Ruby methods with [Lean 4](https://lean-lang.org/) from [RSpec](https://rspec.info/).

**Status: early development; no features are usable yet.**

## minitest-lean

minitest-lean aims to let you formally verify Ruby methods with Lean 4 from [Minitest](https://github.com/minitest/minitest).
It is in early development and has no usable features yet.

For the first release, run **Release** from `main` with `gem: minitest-lean`, then approve the `release` environment.

## Development

```sh
bundle install
bundle exec rake
```

## Releasing

1. Run **Bump Version** from `main` in the Actions tab. `auto` picks the level from commits since the current version's tag. If that tag is missing, release the pending version first or choose a manual level. If the bump branch already exists, use the existing branch.
2. CI does not start automatically on the pull request it opens. Close and reopen it to start CI, then review and merge it.
3. Approve the `release` environment deployment. For an unpublished version, the Release workflow ensures `v<version>` points to the release commit and publishes the gem to RubyGems.org. If publishing fails after tagging, re-run the failed release job.

## License

Released under the [MIT License](LICENSE).
