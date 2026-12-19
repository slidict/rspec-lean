# frozen_string_literal: true

require "minitest/autorun"
require_relative "../calculator"

class CalculatorTest < Minitest::Test
  def setup
    @calculator = Calculator.new
  end

  def test_add
    assert_equal 5, @calculator.add(2, 3)
    assert_equal(-5, @calculator.add(-2, -3))
    assert_equal 1, @calculator.add(-2, 3)
    assert_equal(-1, @calculator.add(2, -3))
    assert_equal 0, @calculator.add(0, 0)
    assert_equal 5, @calculator.add(5, 0)
    assert_equal 5, @calculator.add(0, 5)
  end

  def test_increment
    assert_equal 2, @calculator.increment(1)
    assert_equal 1, @calculator.increment(0)
    assert_equal 0, @calculator.increment(-1)
    assert_equal(-4, @calculator.increment(-5))
  end

  def test_max
    assert_equal 5, @calculator.max(3, 5)
    assert_equal 5, @calculator.max(5, 3)
    assert_equal 3, @calculator.max(3, 3)
    assert_equal(-3, @calculator.max(-3, -5))
    assert_equal(-3, @calculator.max(-5, -3))
    assert_equal 5, @calculator.max(-3, 5)
    assert_equal 3, @calculator.max(3, -5)
    assert_equal 0, @calculator.max(0, 0)
  end

  def test_distance
    assert_equal 0, @calculator.distance(-10, -10)
    assert_equal 9, @calculator.distance(-10, -1)
    assert_equal 10, @calculator.distance(-10, 0)
    assert_equal 20, @calculator.distance(-10, 10)
    assert_equal 9, @calculator.distance(-1, -10)
    assert_equal 0, @calculator.distance(-1, -1)
    assert_equal 1, @calculator.distance(-1, 0)
    assert_equal 11, @calculator.distance(-1, 10)
    assert_equal 10, @calculator.distance(0, -10)
    assert_equal 1, @calculator.distance(0, -1)
    assert_equal 0, @calculator.distance(0, 0)
    assert_equal 10, @calculator.distance(0, 10)
    assert_equal 20, @calculator.distance(10, -10)
    assert_equal 11, @calculator.distance(10, -1)
    assert_equal 10, @calculator.distance(10, 0)
    assert_equal 0, @calculator.distance(10, 10)
  end

  def test_absolute
    assert_equal 5, @calculator.absolute(5)
    assert_equal 5, @calculator.absolute(-5)
    assert_equal 0, @calculator.absolute(0)
    assert_equal 1, @calculator.absolute(-1)
    assert_equal 1, @calculator.absolute(1)
  end
end
