# rspec-lean

rspec-lean aims to let you formally verify Ruby methods with [Lean 4](https://lean-lang.org/) from [RSpec](https://rspec.info/).

**Status: early development; no features are usable yet.**

## Development

```sh
bundle install
bundle exec rspec
```

## Releasing

1. Run the **Bump Version** workflow from the Actions tab. `auto` picks the level from the commits since the last release tag; before the first tag exists, choose a level yourself.
2. CI does not start automatically on the pull request it opens. Close and reopen it to start CI, then review and merge it.
3. Approve the `release` environment deployment. The Release workflow then tags `v<version>` and publishes the gem to RubyGems.org.

## License

Released under the [MIT License](LICENSE).
