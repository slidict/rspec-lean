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

  def test_class_method_shift
    assert_proof ClassMethodCalculator, ".shift", base: Integer, delta: Integer do |base, delta|
      assert_equal(base + delta, ClassMethodCalculator.shift(base, delta:))
    end
  end

  def test_eigenclass_difference
    assert_proof ClassMethodCalculator, ".difference", minuend: Integer, subtrahend: Integer do |minuend, subtrahend|
      assert_equal(minuend - subtrahend, ClassMethodCalculator.difference(subtrahend:, minuend:))
    end
  end

  def test_module_function_clamp_nonneg
    assert_proof ModuleFunctionCalculator, ".clamp_nonneg", value: Integer do |value|
      assert_operator(ModuleFunctionCalculator.clamp_nonneg(value:), :>=, 0)
      assert_equal(value, ModuleFunctionCalculator.clamp_nonneg(value:)) if value >= 0
    end
  end

  def test_wrong_keyword_expectation
    assert_proof WrongKeywordCalculator, ".difference", minuend: Integer, subtrahend: Integer do |minuend, subtrahend|
      assert_equal(subtrahend - minuend, WrongKeywordCalculator.difference(minuend:, subtrahend:))
    end
  end

  def test_list_doubled
    assert_proof IntegrationList, :doubled, xs: [Integer] do |xs|
      assert_equal(xs.length, IntegrationList.new.doubled(xs).length)
      assert_equal(xs.sum * 2, IntegrationList.new.doubled(xs).sum)
    end
  end

  def test_list_tripled
    assert_proof TripledList, :doubled, xs: [Integer] do |xs|
      assert_equal(xs.sum * 2, TripledList.new.doubled(xs).sum)
    end
  end

  def test_list_empty_trap
    assert_proof EmptyTrapList, :total, xs: [Integer] do |xs|
      assert_equal(xs.sum, EmptyTrapList.new.total(xs))
    end
  end

  def test_list_destructive
    assert_proof DestructiveList, :doubled, xs: [Integer] do |xs|
      assert_equal(xs.length, DestructiveList.new.doubled(xs).length)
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
