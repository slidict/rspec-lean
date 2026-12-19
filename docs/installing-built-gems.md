# Installing the built gems

These steps install each built gem in a clean environment, outside this
repository and without Bundler, and check that it loads and proves with Lean.
Use them for an end-to-end check before or after a release. They change
nothing outside a temporary directory.

## Prerequisites

- Ruby 3.2 or later.
- The Lean toolchain in `lean-toolchain`, installed with elan, and `lean` on
  `PATH` (the elan proxy is fine: the gems run the pinned toolchain's own
  binary).
- Network access to RubyGems.org to install the runtime dependencies, or a
  local gem source that has them.

## Build

From the repository root:

```sh
bundle exec rake build
ls pkg
```

`pkg/` then holds `rspec-lean-<version>.gem` and `minitest-lean-<version>.gem`.

## Install each gem in its own clean gem home

Use a new gem home per gem, so each one installs only its own dependencies:

```sh
version=$(ruby -e 'load "lib/rspec_lean/version.rb"; print RSpecLean::VERSION')
work=$(mktemp -d)
for gem in rspec-lean minitest-lean; do
  env -i HOME="$HOME" PATH="$PATH" GEM_HOME="$work/$gem" GEM_PATH="$work/$gem" \
    gem install --no-document "pkg/$gem-$version.gem"
  env -i HOME="$HOME" PATH="$PATH" GEM_HOME="$work/$gem" GEM_PATH="$work/$gem" \
    gem list
done
```

Check the `gem list` output: the rspec-lean home has `rspec-core` and no
`minitest`, and the minitest-lean home has `minitest` and no `rspec-core`.

## Check rspec-lean

Write `$work/distance_spec.rb`:

```ruby
require "rspec/lean"

class Calculator
  def distance(a, b)
    a >= b ? a - b : b - a
  end
end

RSpec.describe Calculator do
  prove(:distance, a: Integer, b: Integer) do |a, b|
    expect(Calculator.new.distance(a, b)).to eq((a - b).abs)
  end
end
```

Run it from `$work`, outside the repository:

```sh
cd "$work"
env -i HOME="$HOME" PATH="$PATH" GEM_HOME="$work/rspec-lean" GEM_PATH="$work/rspec-lean" \
  "$work/rspec-lean/bin/rspec" distance_spec.rb
```

Expect `1 example, 0 failures`. Then change `a - b` to `a - b + 1` in
`distance` and run it again: expect `1 example, 1 failure` with
`Verification unproved for Calculator#distance`.

## Check minitest-lean

Write `$work/distance_test.rb`:

```ruby
require "minitest/autorun"
require "minitest/lean"

class Calculator
  def distance(a, b)
    a >= b ? a - b : b - a
  end
end

class DistanceTest < Minitest::Test
  def test_distance
    assert_proof Calculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal (a - b).abs, Calculator.new.distance(a, b)
    end
  end
end
```

Run it from `$work`:

```sh
env -i HOME="$HOME" PATH="$PATH" GEM_HOME="$work/minitest-lean" GEM_PATH="$work/minitest-lean" \
  ruby distance_test.rb
```

Expect `1 runs, 1 assertions, 0 failures, 0 errors`. The same change to
`distance` must give `1 failures` with the same message.

## Check that each gem stays on its own side

```sh
env -i HOME="$HOME" PATH="$PATH" GEM_HOME="$work/rspec-lean" GEM_PATH="$work/rspec-lean" \
  ruby -e 'require "minitest/lean"'
```

This must fail with a `LoadError`, because rspec-lean does not ship the
Minitest adapter. The same with `rspec/lean` in the minitest-lean home must fail too.

Remove `$work` when done.
