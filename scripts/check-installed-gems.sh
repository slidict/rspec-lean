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

fail_with_output() {
  printf '%s\n' "$2" | tail -n 40 >&2
  fail "$1"
}

[ "$#" -eq 1 ] || usage
name=$1
separator=',[ ]+'
case "$name" in
  rspec-lean)
    framework=rspec-core
    adapter=rspec/lean
    other=minitest
    other_adapter=minitest/lean
    no_pending="(${separator}0 pending)?[[:space:]]*$"
    cases_pass="^[[:space:]]*16 examples${separator}0 failures$no_pending"
    proof_pass="^[[:space:]]*1 examples?${separator}0 failures$no_pending"
    proof_fail="^[[:space:]]*1 examples?${separator}1 failures?$no_pending"
    ;;
  minitest-lean)
    framework=minitest
    adapter=minitest/lean
    other=rspec-core
    other_adapter=rspec/lean
    no_errors="${separator}0 errors${separator}0 skips[[:space:]]*$"
    cases_pass="^[[:space:]]*16 runs${separator}16 assertions${separator}0 failures$no_errors"
    proof_pass="^[[:space:]]*1 runs?${separator}1 assertions?${separator}0 failures$no_errors"
    proof_fail="^[[:space:]]*1 runs?${separator}[0-9]+ assertions?${separator}1 failures?$no_errors"
    ;;
  *) usage ;;
esac

root=$(CDPATH='' cd "$(dirname "$0")/.." && pwd -P) || fail "cannot find the repository"
work=$(env -i PATH="$PATH" ${TMPDIR+"TMPDIR=$TMPDIR"} mktemp -d) || fail "cannot create a temporary directory"
work=$(CDPATH='' cd "$work" && pwd -P) || fail "cannot resolve the temporary directory"
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
run_home=${HOME:-$work}
gem_home="$work/gems"
mkdir "$gem_home" "$work/correct" "$work/violation"
cd "$work/correct"

isolated() {
  env -i HOME="$run_home" PATH="$PATH" GEM_HOME="$gem_home" GEM_PATH="$gem_home" \
    ${http_proxy+"http_proxy=$http_proxy"} ${https_proxy+"https_proxy=$https_proxy"} ${no_proxy+"no_proxy=$no_proxy"} \
    ${HTTP_PROXY+"HTTP_PROXY=$HTTP_PROXY"} ${HTTPS_PROXY+"HTTPS_PROXY=$HTTPS_PROXY"} ${NO_PROXY+"NO_PROXY=$NO_PROXY"} \
    ${SSL_CERT_FILE+"SSL_CERT_FILE=$SSL_CERT_FILE"} ${SSL_CERT_DIR+"SSL_CERT_DIR=$SSL_CERT_DIR"} \
    ${TMPDIR+"TMPDIR=$TMPDIR"} ${RSPEC_LEAN_TIMEOUT:+"RSPEC_LEAN_TIMEOUT=$RSPEC_LEAN_TIMEOUT"} "$@"
}

version=$(isolated ruby --disable-gems -r "$root/lib/rspec_lean/version.rb" \
  -e 'print RSpecLean::VERSION') || fail "cannot read the gem version"
package="pkg/$name-$version.gem"
[ -f "$root/$package" ] || fail "missing $package; run bundle exec rake build first"

install_pinned() {
  dep=$1
  req=$2
  if ! output=$(isolated gem install --norc --no-document --conservative "$dep" -v "$req" 2>&1); then
    fail "installing $dep ($req) failed: $(printf '%s' "$output" | tr '\n' ' ')"
  fi
}

verify_loaded_version() {
  dep=$1
  req=$2
  err_file="$work/verify.err"
  if ! actual=$(isolated ruby -e '
    dep, req, adapter = ARGV
    require adapter
    actual = case dep
             when "prism"
               # rspec_lean requires prism lazily when parsing a source file.
               require "prism"
               Prism::VERSION
             when "rspec-core"
               RSpec::Core::Version::STRING
             when "minitest"
               Minitest::VERSION
             else
               abort "unknown dependency #{dep}"
             end
    unless Gem::Requirement.new(req.split(",")).satisfied_by?(Gem::Version.new(actual))
      abort "#{dep} #{actual} does not satisfy #{req}"
    end
    print actual
  ' "$dep" "$req" "$adapter" 2>"$err_file"); then
    detail=$(cat "$err_file")
    [ -z "$actual" ] || detail="${detail:+$detail
}$actual"
    fail_with_output "expected loaded $dep to satisfy $req" "$detail"
  fi
  printf 'ok: loaded %s %s with %s (satisfies %s)\n' "$dep" "$actual" "$adapter" "$req"
}

if [ -n "${RSPEC_LEAN_PRISM_VERSION:-}" ]; then
  install_pinned prism "$RSPEC_LEAN_PRISM_VERSION"
fi
if [ -n "${RSPEC_LEAN_FRAMEWORK_VERSION:-}" ]; then
  install_pinned "$framework" "$RSPEC_LEAN_FRAMEWORK_VERSION"
fi

if ! output=$(isolated gem install --norc --no-document "$root/$package" 2>&1); then
  fail "installing $name failed: $(printf '%s' "$output" | tr '\n' ' ')"
fi
printf 'ok: installed %s in an isolated gem home\n' "$name"

gems=$(isolated gem list --norc --local) || fail "cannot list installed gems"
printf '%s\n' "$gems" | grep -Eq "^$name " || fail "$name is missing from the gem list"
printf '%s\n' "$gems" | grep -Eq "^$framework " || fail "$framework is missing from the gem list"
if printf '%s\n' "$gems" | grep -Eq "^$other "; then
  fail "$other is present in the gem list"
fi
printf 'ok: %s is installed without %s\n' "$framework" "$other"
printf 'Dependency versions:\n'
printf '%s\n' "$gems" | grep -E "^($framework|prism) "

if [ -n "${RSPEC_LEAN_PRISM_VERSION:-}" ]; then
  verify_loaded_version prism "$RSPEC_LEAN_PRISM_VERSION"
fi
if [ -n "${RSPEC_LEAN_FRAMEWORK_VERSION:-}" ]; then
  verify_loaded_version "$framework" "$RSPEC_LEAN_FRAMEWORK_VERSION"
fi

if ! output=$(isolated ruby -e '
  adapter = ARGV.fetch(0)
  begin
    require adapter
  rescue LoadError => error
    raise unless error.path == adapter
  else
    abort "#{adapter} loaded"
  end
' "$other_adapter" 2>&1); then
  fail_with_output "expected requiring $other_adapter to raise LoadError" "$output"
fi
printf 'ok: requiring %s raises LoadError\n' "$other_adapter"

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

if (timeout = ENV["RSPEC_LEAN_TIMEOUT"])
  RSpecLean.configuration.timeout = Float(timeout)
end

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
RUBY
fi

run_test() {
  if [ "$name" = rspec-lean ]; then
    isolated "$gem_home/bin/rspec" --options /dev/null "$1"
  else
    isolated ruby "$1"
  fi
}

check_cases() {
  output=$(run_test cases.rb 2>&1) || fail_with_output "$1: ordinary tests failed" "$output"
  printf '%s\n' "$output" | grep -Eq "$cases_pass" || fail_with_output "$1: expected 16 passing cases" "$output"
  printf 'ok: %s passes all 16 cases\n' "$1"
}

check_cases "correct implementation"

if ! command -v lean >/dev/null 2>&1; then
  [ "${RSPEC_LEAN_REQUIRE_LEAN:-}" != 1 ] || fail "lean not found (RSPEC_LEAN_REQUIRE_LEAN=1)"
  printf 'skipped: lean not found\n'
  exit 0
fi

output=$(run_test proof.rb 2>&1) || fail_with_output "correct implementation: proof failed" "$output"
printf '%s\n' "$output" | grep -Eq "$proof_pass" ||
  fail_with_output "correct implementation: expected one passing proof" "$output"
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
  fail_with_output "violating implementation: proof unexpectedly passed" "$output"
fi
printf '%s\n' "$output" | grep -Eq "$proof_fail" ||
  fail_with_output "violating implementation: expected one failing proof" "$output"
printf '%s\n' "$output" | grep -Fq 'Verification failed with counterexample for Calculator#distance' ||
  fail_with_output "violating implementation: expected a counterexample failure" "$output"
printf 'ok: proof rejects the violating implementation\n'
