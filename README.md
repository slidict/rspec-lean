# rspec-lean

rspec-lean aims to let you formally verify Ruby methods with [Lean 4](https://lean-lang.org/) from [RSpec](https://rspec.info/).

**Status: early development; no features are usable yet.**

## Development

```sh
bundle install
bundle exec rspec
```

## Releasing

1. Run the **Bump Version** workflow from the Actions tab. `auto` picks the level from the commits since the current version's tag. Choose a level yourself if that tag does not exist. If the bump branch already exists, use the existing branch.
2. CI does not start automatically on the pull request it opens. Close and reopen it to start CI, then review and merge it.
3. Approve the `release` environment deployment. For an unpublished version, the Release workflow ensures `v<version>` points to the release commit and publishes the gem to RubyGems.org. If publishing fails after tagging, re-run the failed release job.

## License

Released under the [MIT License](LICENSE).
