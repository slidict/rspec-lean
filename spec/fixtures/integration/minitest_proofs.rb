# frozen_string_literal: true

# Run in a separate process with Minitest only. Proof tests sit next to
# ordinary ones.
require "minitest/autorun"
require "minitest/lean"
require_relative "calculators"

RSpecLean.configuration.lean = ENV.fetch("INTEGRATION_LEAN") if ENV.key?("INTEGRATION_LEAN")

class IntegrationProofTest < Minitest::Test
  def test_distance
    assert_proof IntegrationCalculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, IntegrationCalculator.new.distance(a, b))
    end
  end

  def test_off_by_one
    assert_proof OffByOneCalculator, :increment, a: Integer do |a|
      assert_equal(a + 1, OffByOneCalculator.new.increment(a))
    end
  end

  def test_trapped_distance
    assert_proof TrappedDistance, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, TrappedDistance.new.distance(a, b))
    end
  end

  def test_early_return
    assert_proof EarlyReturnDistance, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, EarlyReturnDistance.new.distance(a, b))
    end
  end

  def test_ordinary
    assert_equal 2, IntegrationCalculator.new.distance(3, 5)
  end

  def test_rspec_not_loaded
    assert_nil defined?(RSpec::Core)
  end

  def test_format
    assert_proof Label, :format, text: String, enabled: RSpecLean::Boolean do |text, enabled|
      result = Label.new.format(text, enabled)
      if enabled
        assert_equal(text == "" ? "" : "★" + text, result) # rubocop:disable Style/StringConcatenation
      else
        assert_nil(result)
      end
    end
  end

  def test_visible
    assert_proof Label, :visible, text: String, enabled: RSpecLean::Boolean do |text, enabled|
      assert_equal(enabled && text != "", Label.new.visible(text, enabled))
      assert_equal(false, Label.new.visible("", enabled))
      assert(Label.new.visible("★", true))
    end
  end

  def test_flag
    assert_proof Label, :flag, enabled: RSpecLean::Boolean do |enabled|
      if enabled
        assert_equal(false, Label.new.flag(enabled))
      else
        assert_nil(Label.new.flag(enabled))
      end
    end
  end
end
