# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"
require_relative "../../spec/support/lean_toolchain"
require_relative "../../spec/fixtures/integration/calculators"

# Proves with real Lean in this process. The verifier reads the declarations
# below as source, so this file defines no setup hooks.
class MinitestLeanProofTest < Minitest::Test
  def test_proves_distance_over_all_integers
    lean_or_skip
    assert_proof IntegrationCalculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, IntegrationCalculator.new.distance(a, b))
    end
  end

  def test_does_not_prove_an_off_by_one_increment
    lean_or_skip
    error = assert_raises(Minitest::Assertion) do
      assert_proof OffByOneCalculator, :increment, a: Integer do |a|
        assert_equal(a + 1, OffByOneCalculator.new.increment(a))
      end
    end
    assert_includes error.message, "Verification unproved for OffByOneCalculator#increment"
  end

  def test_does_not_prove_a_distance_trapped_at_one_million
    lean_or_skip
    error = assert_raises(Minitest::Assertion) do
      assert_proof TrappedDistance, :distance, a: Integer, b: Integer do |a, b|
        assert_equal((a - b).abs, TrappedDistance.new.distance(a, b))
      end
    end
    assert_includes error.message, "Verification unproved for TrappedDistance#distance"
  end

  def test_proves_an_optional_integer_with_an_unless_guard
    lean_or_skip
    assert_proof Label, :position, enabled: RSpecLean::Boolean do |enabled|
      assert_equal(1, Label.new.position(enabled)) if enabled
      assert_nil(Label.new.position(enabled)) if !enabled
    end
  end

  def test_false_is_not_nil
    lean_or_skip
    error = assert_raises(Minitest::Assertion) do
      assert_proof Label, :flag, enabled: RSpecLean::Boolean do |enabled|
        assert_nil(Label.new.flag(enabled))
      end
    end
    assert_includes error.message, "Verification unproved for Label#flag"
  end

  private

  def lean_or_skip
    missing = LeanToolchain.missing
    return if missing.empty?

    message = "Lean toolchain not on PATH (missing: #{missing.join(', ')})"
    flunk message if LeanToolchain.required?
    skip message
  end
end
