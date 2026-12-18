# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"

# Fixture class used by specification and adapter tests.
class Calculator
  def add(left, right) = left + right
  def increment(value) = value + 1
  def max(left, right) = [left, right].max
  def absolute(number) = number.negative? ? -number : number
end

# Tests for the Minitest::Lean adapter and assertion mapping.
class MinitestLeanTest < Minitest::Test
  def setup
    @previous_verifier = RSpecLean.configuration.verifier
  end

  def teardown
    RSpecLean.configuration.verifier = @previous_verifier
  end

  def test_version_and_error
    assert_match(/\A\d+\.\d+\.\d+\z/, Minitest::Lean::VERSION)
    assert_operator Minitest::Lean::Error, :<, StandardError
  end

  def test_assert_proof_passes_when_proved
    captured = nil
    RSpecLean.configuration.verifier = lambda do |spec|
      captured = spec
      RSpecLean::Result.proved
    end
    assert_proof(Calculator, :increment) do
      forall a: Integer
      returns { |a| a + 1 }
    end

    assert_equal [Calculator, :increment], [captured.target, captured.method_name]
  end

  def test_assert_proof_fails_for_unproved_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.unproved }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :max) do
        forall a: Integer, b: Integer
        ensures { |r, a, b| r >= a && r >= b }
      end
    end

    assert_includes error.message, "unproved"
  end

  def test_assert_proof_fails_with_inputs_for_counterexample_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.counterexample(a: -5) }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :absolute) do
        forall a: Integer
        ensures { |r| r >= 0 }
      end
    end

    assert_includes error.message, "counterexample"
    assert_includes error.message, "a=-5"
  end

  def test_assert_proof_fails_with_reason_for_unsupported_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.unsupported("Float is not supported") }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :add) do
        forall a: Integer, b: Integer
        returns { |a, b| a + b }
      end
    end

    assert_includes error.message, "unsupported"
    assert_includes error.message, "Float is not supported"
  end

  def test_assert_proof_raises_verification_error_for_error_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.error("Lean crashed") }

    error = assert_raises(RSpecLean::VerificationError) do
      assert_proof(Calculator, :add) do
        forall a: Integer, b: Integer
        returns { |a, b| a + b }
      end
    end

    assert_includes error.message, "Lean crashed"
  end

  def test_assert_proof_raises_specification_error_for_invalid_dsl
    assert_raises(RSpecLean::SpecificationError) do
      assert_proof(Calculator, :add) { returns { |a, b| a + b } }
    end
  end
end
