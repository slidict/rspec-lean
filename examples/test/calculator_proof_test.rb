# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"
require_relative "../calculator"

class CalculatorProofTest < Minitest::Test
  def test_add
    assert_proof Calculator, :add, a: Integer, b: Integer do |a, b|
      assert_equal(a + b, Calculator.new.add(a, b))
    end
  end

  def test_increment
    assert_proof Calculator, :increment, a: Integer do |a|
      assert_equal(a + 1, Calculator.new.increment(a))
    end
  end

  def test_max
    assert_proof Calculator, :max, a: Integer, b: Integer do |a, b|
      result = Calculator.new.max(a, b)
      assert_operator result, :>=, a
      assert_operator result, :>=, b
      assert(result == a || result == b)
    end
  end

  def test_absolute
    assert_proof Calculator, :absolute, a: Integer do |a|
      result = Calculator.new.absolute(a)
      assert_operator result, :>=, 0
      assert(result == a || result == -a)
    end
  end

  def test_distance
    assert_proof Calculator, :distance, a: Integer, b: Integer do |a, b|
      assert_equal((a - b).abs, Calculator.new.distance(a, b))
    end
  end
end
