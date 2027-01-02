# Checking the built gems

From the repository root, build both gems and check each one with Ruby 3.2 or
later and access to RubyGems.org for the runtime dependencies:

```sh
bundle exec rake build
sh scripts/check-installed-gems.sh rspec-lean
sh scripts/check-installed-gems.sh minitest-lean
```

The script installs the selected package from `pkg/` into an empty temporary
gem home. It runs outside the checkout without Bundler and checks that the gem
list contains the selected framework and omits the other framework. Requiring
the other adapter must raise `LoadError`. By default, the script installs the
latest compatible releases for missing dependencies, can use compatible Ruby
default gems, and prints dependency versions. The script removes its temporary
project and gem home on exit.

Set `RSPEC_LEAN_PRISM_VERSION` or `RSPEC_LEAN_FRAMEWORK_VERSION` to a RubyGems
version requirement (for example, `0.19.0`, `~> 1.0`, or `">= 2.3, < 3"`) to
ensure `prism` or the selected framework (`rspec-core` or `minitest`) is
installed with `--conservative` before installing the built gem (reusing a
compatible Ruby default gem without rebuilding it, such as Prism `0.19.0` on
Ruby 3.3), then verify that the version loaded with the adapter satisfies the
requirement. Empty values are ignored. When checking `minitest-lean` with
Prism 0.19.0, set `RSPEC_LEAN_FRAMEWORK_VERSION="< 6"` because Minitest 6
requires Prism 1.5 or later.

Put the Lean version pinned in [lean-toolchain](../lean-toolchain) on `PATH` to
run the proof checks. Without Lean, the script runs the install, dependency
and ordinary test checks and reports a skip. Set `RSPEC_LEAN_REQUIRE_LEAN=1`
to make missing Lean an error. Set `RSPEC_LEAN_TIMEOUT` to override the
per-proof timeout in seconds, including fractional values. CI requires Lean and
uses 180 seconds.

## Calculator

Both projects start with this `calculator.rb`:

```ruby
class Calculator
  def distance(a, b)
    a >= b ? a - b : b - a
  end
end
```

The finite test can also be written data-driven, as the 16 pairs below show.
Only the proof covers all integers within the stated
[Ruby semantics](ruby-semantics.md) and [trust boundary](design/api.md#trust-boundary).

## RSpec

`cases.rb` runs the 16 ordinary tests.

```ruby
require "rspec/lean"
require_relative "calculator"

RSpec.describe Calculator do
  [-10, -1, 0, 10].repeated_permutation(2) do |a, b|
    it "returns the distance from #{a} to #{b}" do
      raise "incorrect distance" unless Calculator.new.distance(a, b) == (a - b).abs
    end
  end
end
```

`proof.rb` runs one proof.

```ruby
require "rspec/lean"
require_relative "calculator"

if (timeout = ENV["RSPEC_LEAN_TIMEOUT"])
  RSpecLean.configuration.timeout = Float(timeout)
end

RSpec.describe Calculator do
  prove :distance, a: Integer, b: Integer do |a, b|
    expect(Calculator.new.distance(a, b)).to eq((a - b).abs)
  end
end
```

## Minitest

`cases.rb` runs the 16 ordinary tests.

```ruby
require "minitest/autorun"
require "minitest/lean"
require_relative "calculator"

class DistanceTest < Minitest::Test
  [-10, -1, 0, 10].repeated_permutation(2) do |a, b|
    define_method("test_distance_#{a}_#{b}") do
      assert_equal (a - b).abs, Calculator.new.distance(a, b)
    end
  end
end
```

`proof.rb` runs one proof.

```ruby
require "minitest/autorun"
require "minitest/lean"
require_relative "calculator"

if (timeout = ENV["RSPEC_LEAN_TIMEOUT"])
  RSpecLean.configuration.timeout = Float(timeout)
end

class DistanceProofTest < Minitest::Test
  def test_distance
    assert_proof Calculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal (a - b).abs, Calculator.new.distance(a, b)
    end
  end
end
```

## A violation outside the 16 pairs

The second project uses this `calculator.rb` with the same test and proof files:

```ruby
class Calculator
  def distance(a, b)
    if a == 1_000_000 && b == 0
      0
    elsif a >= b
      a - b
    else
      b - a
    end
  end
end
```

With the original implementation, all 16 cases and the proof pass. With the
replacement, all 16 cases still pass, and the proof fails with a nonzero status
and `Verification failed with counterexample for Calculator#distance`.
