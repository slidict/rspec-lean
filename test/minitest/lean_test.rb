# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"
require_relative "../../spec/support/calculator"

# Tests for the Minitest::Lean adapter and assertion mapping.
class MinitestLeanTest < Minitest::Test
  def setup
    @previous_verifier = RSpecLean.configuration.verifier
  end

  def teardown
    RSpecLean.configuration.verifier = @previous_verifier
  end

  def test_default_failure
    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :increment, a: Integer) { |a| a }
    end
    assert_includes error.message, "Verification unsupported for Calculator#increment"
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
    line = __LINE__ + 1
    assert_proof(Calculator, :increment, a: Integer) { |a| raise a.to_s }

    assert_equal [__FILE__, line], captured.location
    assert_equal [Calculator, :increment], [captured.target, captured.method_name]
  end

  def test_assert_proof_fails_for_unproved_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.unproved }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :max, a: Integer, b: Integer) { |a, b| raise (a + b).to_s }
    end

    assert_includes error.message, "unproved"
  end

  def test_assert_proof_fails_with_inputs_for_counterexample_status
    result = RSpecLean::Result.counterexample({ a: -5 }, message: "must be non-negative")
    RSpecLean.configuration.verifier = ->(_spec) { result }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :absolute, a: Integer) { |a| raise a.to_s }
    end

    assert_match(/counterexample.*a=-5.*must be non-negative/, error.message)
  end

  def test_assert_proof_fails_with_reason_for_unsupported_status
    result = RSpecLean::Result.unsupported("Float is not supported", message: "use Integer")
    RSpecLean.configuration.verifier = ->(_spec) { result }

    error = assert_raises(Minitest::Assertion) do
      assert_proof(Calculator, :add, a: Integer, b: Integer) { |a, b| raise (a + b).to_s }
    end

    assert_match(/unsupported.*Float is not supported.*use Integer/, error.message)
  end

  def test_assert_proof_raises_verification_error_for_error_status
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.error("Lean crashed") }

    error = assert_raises(RSpecLean::VerificationError) do
      assert_proof(Calculator, :add, a: Integer, b: Integer) { |a, b| raise (a + b).to_s }
    end

    assert_includes error.message, "Lean crashed"
  end

  def test_assert_proof_raises_specification_error_for_invalid_dsl
    assert_raises(RSpecLean::SpecificationError) do
      assert_proof(Calculator, :add) { raise "unexpected execution" }
    end
  end

  def test_invalid_verifiers
    [nil, Object.new].each do |verifier|
      RSpecLean.configuration.verifier = verifier
      error = assert_raises(RSpecLean::VerificationError) do
        assert_proof(Calculator, :increment, a: Integer) { |a| a }
      end
      assert_includes error.message, "respond to call"
    end
  end

  def test_verifier_exception_cause
    original = ArgumentError.new("bad input")
    RSpecLean.configuration.verifier = ->(_) { raise original }
    error = assert_raises(RSpecLean::VerificationError) do
      assert_proof(Calculator, :increment, a: Integer) { |a| a }
    end
    assert_same original, error.cause
  end
end

# Tests for singleton and keyword declarations through Minitest::Lean.
class MinitestLeanSingletonTest < Minitest::Test
  def setup
    @previous_verifier = RSpecLean.configuration.verifier
    @mod = Module.new do
      module_function

      def shift(base, delta:) = base + delta
    end
  end

  def teardown
    RSpecLean.configuration.verifier = @previous_verifier
  end

  def test_assert_proof_supports_singleton_and_keyword_methods
    captured = nil
    RSpecLean.configuration.verifier = ->(spec) { (captured = spec) && RSpecLean::Result.proved }
    assert_proof(@mod, ".shift", base: Integer, delta: Integer) { |base, delta| raise (base + delta).to_s }

    assert_equal [@mod, :shift, :singleton], [captured.target, captured.method_name, captured.kind]
  end

  def test_singleton_failure_formats_with_dot_label
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.unproved }
    error = assert_raises(Minitest::Assertion) do
      assert_proof(@mod, ".shift", base: Integer, delta: Integer) { |base, delta| raise (base + delta).to_s }
    end

    assert_includes error.message, ".shift"
  end
end
