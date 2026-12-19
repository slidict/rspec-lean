#!/bin/sh
set -eu

usage() {
  printf 'Usage: %s {rspec-lean|minitest-lean}\n' "$0" >&2
  exit 2
}

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

[ "$#" -eq 1 ] || usage
name=$1
case "$name" in
  rspec-lean)
    framework=rspec-core
    other=minitest
    cases_pass='^16 examples, 0 failures$'
    proof_pass='^1 example, 0 failures$'
    proof_fail='^1 example, 1 failure$'
    ;;
  minitest-lean)
    framework=minitest
    other=rspec-core
    cases_pass='^16 runs, 16 assertions, 0 failures, 0 errors, 0 skips$'
    proof_pass='^1 runs, 1 assertions, 0 failures, 0 errors, 0 skips$'
    proof_fail='^1 runs, [0-9]+ assertions, 1 failures, 0 errors, 0 skips$'
    ;;
  *) usage ;;
esac

root=$(CDPATH='' cd "$(dirname "$0")/.." && pwd -P) || fail "cannot find the repository"
version=$(env -i PATH="$PATH" ruby --disable-gems -r "$root/lib/rspec_lean/version.rb" \
  -e 'print RSpecLean::VERSION') || fail "cannot read the gem version"
package="pkg/$name-$version.gem"
[ -f "$root/$package" ] || fail "missing $package; run bundle exec rake build first"

work=$(env -i PATH="$PATH" mktemp -d) || fail "cannot create a temporary directory"
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
gem_home="$work/gems"
mkdir "$gem_home" "$work/correct" "$work/violation"
cd "$work/correct"

isolated() {
  env -i HOME="$work" PATH="$PATH" GEM_HOME="$gem_home" GEM_PATH="$gem_home" "$@"
}

if ! output=$(isolated gem install --norc --no-document "$root/$package" 2>&1); then
  fail "installing $name failed: $(printf '%s' "$output" | tr '\n' ' ')"
fi
printf 'ok: installed %s in a clean gem home\n' "$name"

gems=$(isolated gem list --norc --local --no-versions) || fail "cannot list installed gems"
printf '%s\n' "$gems" | grep -Fxq "$name" || fail "$name is missing from the gem list"
printf '%s\n' "$gems" | grep -Fxq "$framework" || fail "$framework is missing from the gem list"
if printf '%s\n' "$gems" | grep -Fxq "$other"; then
  fail "$other is present in the gem list"
fi
printf 'ok: %s is installed without %s\n' "$framework" "$other"

cat > calculator.rb <<'RUBY'
class Calculator
  def distance(a, b)
    a >= b ? a - b : b - a
  end
end
RUBY

if [ "$name" = rspec-lean ]; then
  cat > cases.rb <<'RUBY'
require "rspec/lean"
require_relative "calculator"

RSpec.describe Calculator do
  [-10, -1, 0, 10].repeated_permutation(2) do |a, b|
    it "returns the distance from #{a} to #{b}" do
      raise "incorrect distance" unless Calculator.new.distance(a, b) == (a - b).abs
    end
  end
end
RUBY
  cat > proof.rb <<'RUBY'
require "rspec/lean"
require_relative "calculator"

RSpec.describe Calculator do
  prove :distance, a: Integer, b: Integer do |a, b|
    expect(Calculator.new.distance(a, b)).to eq((a - b).abs)
  end
end
RUBY
else
  cat > cases.rb <<'RUBY'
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
RUBY
  cat > proof.rb <<'RUBY'
require "minitest/autorun"
require "minitest/lean"
require_relative "calculator"

class DistanceProofTest < Minitest::Test
  def test_distance
    assert_proof Calculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal (a - b).abs, Calculator.new.distance(a, b)
    end
  end
end
RUBY
fi

run_test() {
  if [ "$name" = rspec-lean ]; then
    isolated "$gem_home/bin/rspec" "$1"
  else
    isolated ruby "$1"
  fi
}

check_cases() {
  output=$(run_test cases.rb 2>&1) || fail "$1: ordinary tests failed"
  printf '%s\n' "$output" | grep -Eq "$cases_pass" || fail "$1: expected 16 passing cases"
  printf 'ok: %s passes all 16 cases\n' "$1"
}

check_cases "correct implementation"

if ! command -v lean >/dev/null 2>&1; then
  [ "${RSPEC_LEAN_REQUIRE_LEAN:-}" != 1 ] || fail "lean not found (RSPEC_LEAN_REQUIRE_LEAN=1)"
  printf 'skipped: lean not found\n'
  exit 0
fi

output=$(run_test proof.rb 2>&1) || fail "correct implementation: proof failed"
printf '%s\n' "$output" | grep -Eq "$proof_pass" || fail "correct implementation: expected one passing proof"
printf 'ok: correct implementation passes the proof\n'

cp cases.rb proof.rb "$work/violation"
cd "$work/violation"
cat > calculator.rb <<'RUBY'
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
RUBY

check_cases "violating implementation"

if output=$(run_test proof.rb 2>&1); then
  fail "violating implementation: proof unexpectedly passed"
fi
printf '%s\n' "$output" | grep -Eq "$proof_fail" || fail "violating implementation: expected one failing proof"
printf '%s\n' "$output" | grep -Eq 'Verification (unproved|failed with counterexample) for Calculator#distance' ||
  fail "violating implementation: expected a specification violation"
printf 'ok: proof rejects the violating implementation\n'
