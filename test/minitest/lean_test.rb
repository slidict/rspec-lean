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

require "tmpdir"
require_relative "../../spec/fixtures/integration/calculators"

# Tests the default pipeline's counterexample, disagreement, and unproved
# display through Minitest::Lean without requiring a real Lean installation.
# Defines no setup hooks so the parser accepts the proof declarations.
class MinitestLeanCounterexampleTest < Minitest::Test
  def test_assert_proof_reports_counterexample_details_without_calling_target_method
    called = false
    trace = TracePoint.new(:call) do |tp|
      called = true if tp.defined_class == OffByOneCalculator && tp.method_id == :increment
    end
    assertion_line = nil

    error = with_fake_lean(<<~SH) do
      if [ "$2" = "Warmup.lean" ]; then exit 0; fi
      echo "'counterexample_claim' does not depend on any axioms"
      exit 0
    SH
      trace.enable do
        assert_raises(Minitest::Assertion) do
          assertion_line = __LINE__ + 2
          assert_proof OffByOneCalculator, :increment, a: Integer do |a|
            assert_equal(a + 1, OffByOneCalculator.new.increment(a))
          end
        end
      end
    end

    refute called
    assert_includes error.message, "Verification failed with counterexample for OffByOneCalculator#increment"
    assert_includes error.message, "a=0"
    assert_includes error.message, "left=2, right=1 (==)"
    assert_includes error.message, "at #{__FILE__}:#{assertion_line}"
  end

  def test_assert_proof_raises_verification_error_on_counterexample_disagreement
    error = with_fake_lean(<<~SH) do
      if [ "$2" = "Warmup.lean" ]; then exit 0; fi
      line=$(grep -n ':= by' Proof.lean | head -n 1 | cut -d: -f1)
      echo "Proof.lean:$((line + 1)):2: error: tactic 'decide' failed" >&2
      exit 1
    SH
      assert_raises(RSpecLean::VerificationError) do
        assert_proof OffByOneCalculator, :increment, a: Integer do |a|
          assert_equal(a + 1, OffByOneCalculator.new.increment(a))
        end
      end
    end

    assert_includes error.message, "disagreed"
    assert_includes error.message, "a=0"
  end

  def test_assert_proof_reports_checked_count_when_unproved
    error = with_fake_lean(<<~SH) do
      if [ "$2" = "Warmup.lean" ]; then exit 0; fi
      line=$(grep -n ':= by' Proof.lean | head -n 1 | cut -d: -f1)
      echo "Proof.lean:$((line + 1)):2: error: unsolved goals" >&2
      exit 1
    SH
      assert_raises(Minitest::Assertion) do
        assert_proof IntegrationCalculator, :distance, a: Integer, b: Integer do |a, b|
          assert_equal((a - b).abs, IntegrationCalculator.new.distance(a, b))
        end
      end
    end

    assert_includes error.message, "Verification unproved for IntegrationCalculator#distance"
    assert_match(/no counterexample found in \d+ checked combinations \(not proved\)/, error.message)
  end

  private

  def with_fake_lean(script)
    previous = RSpecLean.configuration.lean
    Dir.mktmpdir do |dir|
      path = File.join(dir, "lean")
      File.write(path, "#!/bin/sh\n#{script}\n", perm: 0o700)
      RSpecLean.configuration.lean = path
      yield
    end
  ensure
    RSpecLean.configuration.lean = previous
  end
end
